import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:workmanager/workmanager.dart';

const siteUrl = 'https://nexorabdshop.online/';
const blue = Color(0xFF1D4ED8);
final notifications = FlutterLocalNotificationsPlugin();
const adminService = MethodChannel('nexora/admin_service');
Future<void> startBg() async { try { await adminService.invokeMethod('start'); } catch (_) {} }
Future<void> stopBg() async { try { await adminService.invokeMethod('stop'); } catch (_) {} }
Future<void> askBattery() async { try { await adminService.invokeMethod('battery'); } catch (_) {} }

Future<void> showNotif(int id, String title, String body) async {
  await notifications.show(
      id: id,
      title: title,
      body: body,
      notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails('nexora_admin', 'Nexora Admin',
              channelDescription: 'নতুন অর্ডারের নোটিফিকেশন',
              importance: Importance.max,
              priority: Priority.high,
              icon: '@mipmap/ic_launcher')));
}

/// Polls the admin-only endpoint with the saved admin session cookie.
/// Only a logged-in admin device ever receives order notifications.
Future<void> checkOrders() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final cookie = prefs.getString('adminCookie') ?? '';
    if (cookie.isEmpty) return;
    final res = await http.get(Uri.parse('${siteUrl}api/admin/notifications'),
        headers: {'Cookie': cookie}).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) return;
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final order = data['latest_order'] as Map<String, dynamic>?;
    if (order == null) return;
    final id = order['id'] as int;
    final seen = prefs.getInt('lastOrderId') ?? 0;
    if (seen > 0 && id > seen) {
      await showNotif(5000 + id, 'নতুন অর্ডার এসেছে! 🛒',
          "${order['customer_name']} — ৳${order['total']} (${order['code']})");
    }
    await prefs.setInt('lastOrderId', id);
  } catch (_) {}
}

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    await notifications.initialize(
        settings: const InitializationSettings(
            android: AndroidInitializationSettings('@mipmap/ic_launcher')));
    await checkOrders();
    return true;
  });
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await notifications.initialize(
      settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher')));
  await Workmanager().initialize(callbackDispatcher);
  await Workmanager().registerPeriodicTask('nexora-admin-check', 'nexoraAdminCheck',
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected));
  final prefs = await SharedPreferences.getInstance();
  if ((prefs.getString('adminCookie') ?? '').isNotEmpty) await startBg();
  runApp(const NexoraAdminApp());
}

class NexoraAdminApp extends StatelessWidget {
  const NexoraAdminApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Nexora Admin',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: blue, useMaterial3: true),
        home: const Gate(),
      );
}

class Gate extends StatefulWidget {
  const Gate({super.key});
  @override
  State<Gate> createState() => _GateState();
}

class _GateState extends State<Gate> {
  bool? loggedIn;
  @override
  void initState() {
    super.initState();
    SharedPreferences.getInstance().then((p) {
      if (mounted) {
        setState(() => loggedIn = (p.getString('adminCookie') ?? '').isNotEmpty);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    if (loggedIn == null) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    return loggedIn!
        ? PanelPage(onLogout: () => setState(() => loggedIn = false))
        : LoginPage(onLogin: () => setState(() => loggedIn = true));
  }
}

Future<bool> requestNotifPermission() async {
  final android = notifications
      .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
  return await android?.requestNotificationsPermission() ?? false;
}

class LoginPage extends StatefulWidget {
  final VoidCallback onLogin;
  const LoginPage({super.key, required this.onLogin});
  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final email = TextEditingController();
  final password = TextEditingController();
  bool busy = false, showPass = false, notifOn = false;
  String error = '';

  @override
  void initState() {
    super.initState();
    notifications
        .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()
        ?.areNotificationsEnabled()
        .then((v) { if (mounted) setState(() => notifOn = v ?? false); });
  }

  Future<void> login() async {
    setState(() { busy = true; error = ''; });
    try {
      final res = await http.post(Uri.parse('${siteUrl}api/login'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'email': email.text.trim(), 'password': password.text}))
          .timeout(const Duration(seconds: 20));
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      if (res.statusCode != 200 || data['ok'] != true) {
        setState(() => error = '${data['error'] ?? 'লগইন হয়নি। আবার চেষ্টা করুন।'}');
        return;
      }
      final setCookie = res.headers['set-cookie'] ?? '';
      final cookie = setCookie.split(';').first.trim();
      if (!cookie.startsWith('nexora_session=')) {
        setState(() => error = 'লগইন হয়নি। আবার চেষ্টা করুন।');
        return;
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('adminCookie', cookie);
      await prefs.remove('lastOrderId');
      await requestNotifPermission();
      await checkOrders(); await startBg(); await askBattery();
      widget.onLogin();
    } catch (_) {
      setState(() => error = 'ইন্টারনেট সংযোগ পাওয়া যাচ্ছে না।');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(28),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const SizedBox(height: 40),
            const Center(child: Text('N',
                style: TextStyle(fontSize: 84, fontWeight: FontWeight.w900, color: blue))),
            const Center(child: Text('Nexora Admin',
                style: TextStyle(fontSize: 30, fontWeight: FontWeight.w800))),
            const Center(child: Text('শুধু অ্যাডমিনের জন্য',
                style: TextStyle(fontSize: 16, color: Colors.grey))),
            const SizedBox(height: 36),
            TextField(controller: email, keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'অ্যাডমিন ইমেইল',
                    prefixIcon: Icon(Icons.email_outlined), border: OutlineInputBorder())),
            const SizedBox(height: 16),
            TextField(controller: password, obscureText: !showPass,
                decoration: InputDecoration(labelText: 'পাসওয়ার্ড',
                    prefixIcon: const Icon(Icons.lock_outline),
                    border: const OutlineInputBorder(),
                    suffixIcon: IconButton(
                        icon: Icon(showPass ? Icons.visibility_off : Icons.visibility),
                        onPressed: () => setState(() => showPass = !showPass)))),
            if (error.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(error, style: const TextStyle(color: Colors.red, fontSize: 15)),
            ],
            const SizedBox(height: 22),
            FilledButton(
              onPressed: busy ? null : login,
              style: FilledButton.styleFrom(
                  backgroundColor: blue, padding: const EdgeInsets.symmetric(vertical: 16)),
              child: busy
                  ? const SizedBox(height: 22, width: 22,
                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5))
                  : const Text('লগইন করুন', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            ),
            const SizedBox(height: 28),
            Card(
              child: SwitchListTile(
                secondary: const Icon(Icons.notifications_active_outlined, color: blue),
                title: const Text('অর্ডার নোটিফিকেশন',
                    style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('নতুন অর্ডার এলেই এই ফোনে জানাবে'),
                value: notifOn,
                onChanged: (v) async {
                  if (v) {
                    final granted = await requestNotifPermission();
                    if (mounted) setState(() => notifOn = granted);
                    if (granted) {
                      await showNotif(1, 'Nexora Admin',
                          'নোটিফিকেশন চালু হয়েছে — নতুন অর্ডার এলেই জানাব।');
                    }
                  } else if (mounted) {
                    setState(() => notifOn = false);
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                        content: Text('ফোনের Settings থেকে Nexora Admin-এর নোটিফিকেশন বন্ধ করুন।')));
                  }
                },
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class PanelPage extends StatefulWidget {
  final VoidCallback onLogout;
  const PanelPage({super.key, required this.onLogout});
  @override
  State<PanelPage> createState() => _PanelPageState();
}

class _PanelPageState extends State<PanelPage> {
  late final WebViewController controller;
  bool loading = true;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(Colors.white)
      ..enableZoom(false)
      ..setNavigationDelegate(NavigationDelegate(
        onPageStarted: (_) { if (mounted) setState(() => loading = true); },
        onPageFinished: (url) async {
          if (mounted) setState(() => loading = false);
          checkOrders();
          // Panel logout returns to /login: clear saved session, back to app login.
          if (url.contains('/login')) {
            final prefs = await SharedPreferences.getInstance();
            await prefs.remove('adminCookie'); await stopBg();
            widget.onLogout();
          }
        },
        onNavigationRequest: (req) {
          final url = req.url;
          if (url.startsWith('https://nexorabdshop.online') ||
              url.startsWith('https://www.nexorabdshop.online')) {
            return NavigationDecision.navigate;
          }
          launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
          return NavigationDecision.prevent;
        },
      ));
    loadPanel();
    checkOrders();
    timer = Timer.periodic(const Duration(minutes: 1), (_) => checkOrders());
  }

  Future<void> loadPanel() async {
    final prefs = await SharedPreferences.getInstance();
    final cookie = prefs.getString('adminCookie') ?? '';
    final value = cookie.contains('=') ? cookie.substring(cookie.indexOf('=') + 1) : '';
    if (value.isNotEmpty) {
      await WebViewCookieManager().setCookie(WebViewCookie(
          name: 'nexora_session', value: value, domain: 'nexorabdshop.online', path: '/'));
    }
    await controller.loadRequest(Uri.parse('${siteUrl}panel'));
  }

  @override
  void dispose() { timer?.cancel(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (await controller.canGoBack()) { await controller.goBack(); }
        else { SystemNavigator.pop(); }
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: blue, foregroundColor: Colors.white,
          title: const Text('Nexora Admin', style: TextStyle(fontWeight: FontWeight.w800)),
          actions: [
            IconButton(
              icon: const Icon(Icons.notifications_active),
              tooltip: 'নোটিফিকেশন',
              onPressed: () async {
                final granted = await requestNotifPermission();
                await showNotif(1, 'Nexora Admin',
                    granted
                        ? 'নোটিফিকেশন চালু আছে — অ্যাপ বন্ধ থাকলেও নতুন অর্ডার এলেই জানাব। ব্যাটারি সেভারে Allow/Unrestricted রাখুন।'
                        : 'নোটিফিকেশন বন্ধ আছে। ফোনের Settings থেকে চালু করুন।');
                await startBg(); await askBattery(); checkOrders();
              },
            ),
            IconButton(
              icon: const Icon(Icons.refresh),
              tooltip: 'রিফ্রেশ',
              onPressed: () => controller.reload(),
            ),
          ],
        ),
        body: Stack(children: [
          WebViewWidget(controller: controller),
          if (loading)
            Container(color: Colors.white, child: const Center(child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('N', style: TextStyle(fontSize: 72, fontWeight: FontWeight.w900, color: blue)),
                Text('Nexora Admin', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800)),
                SizedBox(height: 24), CircularProgressIndicator(),
              ]))),
        ]),
      ),
    );
  }
}
