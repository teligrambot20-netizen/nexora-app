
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
final notifications = FlutterLocalNotificationsPlugin();

Future<void> showNotif(int id, String title, String body) async {
  await notifications.show(id: id, title: title, body: body, notificationDetails: const NotificationDetails(android: AndroidNotificationDetails(
      'nexora', 'Nexora', channelDescription: 'Nexora notifications',
      importance: Importance.high, priority: Priority.high,
      icon: '@mipmap/ic_launcher')));
}

Future<void> checkNotifications() async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final since = prefs.getInt('lastNotifId') ?? 0;
    final res = await http.get(Uri.parse('${siteUrl}api/notifications?since=$since')).timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) return;
    final data = jsonDecode(res.body) as Map<String, dynamic>;
    final list = (data['notifications'] as List).cast<Map<String, dynamic>>();
    var maxId = since;
    for (final n in list.reversed) {
      final id = n['id'] as int;
      if (since > 0) await showNotif(1000 + id, '${n['title']}', '${n['body']}');
      if (id > maxId) maxId = id;
    }
    await prefs.setInt('lastNotifId', maxId);
    final offer = data['offer'] as Map<String, dynamic>?;
    if (offer != null) {
      final hours = (offer['hours'] as num?)?.toDouble() ?? 1;
      final last = prefs.getInt('lastOfferAt') ?? 0;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (last == 0) { await prefs.setInt('lastOfferAt', now); }
      else if (now - last >= hours * 3600 * 1000) {
        await showNotif(7, '${offer['title']}', '${offer['body']}');
        await prefs.setInt('lastOfferAt', now);
      }
    }
  } catch (_) {}
}

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    await notifications.initialize(settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')));
    await checkNotifications();
    return true;
  });
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await notifications.initialize(settings: const InitializationSettings(android: AndroidInitializationSettings('@mipmap/ic_launcher')));
  await notifications.resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>()?.requestNotificationsPermission();
  await Workmanager().initialize(callbackDispatcher);
  await Workmanager().registerPeriodicTask('nexora-check', 'nexoraCheck',
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected));
  runApp(const NexoraApp());
}

class NexoraApp extends StatelessWidget {
  const NexoraApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'Nexora', debugShowCheckedModeBanner: false,
        theme: ThemeData(colorSchemeSeed: const Color(0xFF1D4ED8), useMaterial3: true),
        home: const HomePage());
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});
  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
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
        onPageFinished: (_) { if (mounted) setState(() => loading = false); checkAdminOrders(); },
        onNavigationRequest: (req) {
          final url = req.url;
          if (url.startsWith('https://nexorabdshop.online') || url.startsWith('https://www.nexorabdshop.online')) {
            return NavigationDecision.navigate;
          }
          launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
          return NavigationDecision.prevent;
        },
      ))
      ..loadRequest(Uri.parse(siteUrl));
    checkNotifications();
    timer = Timer.periodic(const Duration(minutes: 1), (_) { checkNotifications(); checkAdminOrders(); });
  }

  Future<void> checkAdminOrders() async {
    try {
      final result = await controller.runJavaScriptReturningResult(
        "fetch('/api/admin/notifications',{credentials:'include'}).then(r=>r.ok?r.text():'').catch(()=> '')");
      var text = result.toString();
      if (text.startsWith('"') && text.endsWith('"')) {
        text = jsonDecode(text) as String;
      }
      if (text.isEmpty || !text.contains('latest_order')) return;
      final data = jsonDecode(text) as Map<String, dynamic>;
      final order = data['latest_order'] as Map<String, dynamic>?;
      if (order == null) return;
      final id = order['id'] as int;
      final prefs = await SharedPreferences.getInstance();
      final seen = prefs.getInt('lastOrderId') ?? 0;
      if (seen > 0 && id > seen) {
        await showNotif(5000 + id, 'নতুন অর্ডার এসেছে!', "${order['customer_name']} — ৳${order['total']} (${order['code']})");
      }
      await prefs.setInt('lastOrderId', id);
    } catch (_) {}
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
      child: Scaffold(body: SafeArea(child: Stack(children: [
        WebViewWidget(controller: controller),
        if (loading) Container(color: Colors.white, child: const Center(child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text('N', style: TextStyle(fontSize: 72, fontWeight: FontWeight.w900, color: Color(0xFF1D4ED8))),
            Text('Nexora', style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800)),
            SizedBox(height: 24), CircularProgressIndicator(),
          ]))),
      ]))),
    );
  }
}
