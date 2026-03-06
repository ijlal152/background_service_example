import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:shared_preferences/shared_preferences.dart';

final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin =
    FlutterLocalNotificationsPlugin();

const AndroidNotificationChannel foregroundChannel = AndroidNotificationChannel(
  'my_foreground',
  'MY FOREGROUND SERVICE',
  description: 'This channel is used for important notifications.',
  importance: Importance.low,
);

const AndroidNotificationChannel localAlertsChannel =
    AndroidNotificationChannel(
      'local_alerts',
      'Local Alerts',
      description: 'Alerts shown when app goes to background.',
      importance: Importance.high,
    );

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeService();
  runApp(const MyApp());
}

Future<void> initializeService() async {
  final service = FlutterBackgroundService();

  if (Platform.isAndroid || Platform.isIOS) {
    await flutterLocalNotificationsPlugin.initialize(
      const InitializationSettings(
        iOS: DarwinInitializationSettings(),
        android: AndroidInitializationSettings('ic_bg_service_small'),
      ),
    );
  }

  final androidNotifications = flutterLocalNotificationsPlugin
      .resolvePlatformSpecificImplementation<
        AndroidFlutterLocalNotificationsPlugin
      >();

  await androidNotifications?.createNotificationChannel(foregroundChannel);
  await androidNotifications?.createNotificationChannel(localAlertsChannel);
  await androidNotifications?.requestNotificationsPermission();

  await service.configure(
    androidConfiguration: AndroidConfiguration(
      onStart: onStart,
      autoStart: true,
      isForegroundMode: true,
      notificationChannelId: 'my_foreground',
      initialNotificationTitle: 'AWESOME SERVICE',
      initialNotificationContent: 'Initializing',
      foregroundServiceNotificationId: 888,
    ),
    iosConfiguration: IosConfiguration(
      autoStart: true,
      onForeground: onStart,
      onBackground: onIosBackground,
    ),
  );

  await service.startService();
}

class MyApp extends StatefulWidget {
  const MyApp({super.key});
  @override
  State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  String text = 'Stop Service';
  bool _backgroundNoticeSent = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _backgroundNoticeSent = false;
      return;
    }

    if ((state == AppLifecycleState.inactive ||
            state == AppLifecycleState.paused ||
            state == AppLifecycleState.detached) &&
        !_backgroundNoticeSent) {
      _backgroundNoticeSent = true;
      _showMinimizedNotification();
    }
  }

  Future<void> _showMinimizedNotification() async {
    await flutterLocalNotificationsPlugin.show(
      1001,
      'App Running In Background',
      'Background service is active and logging every second.',
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'local_alerts',
          'Local Alerts',
          channelDescription: 'Alerts shown when app goes to background.',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        appBar: AppBar(title: Text('Service App')),
        body: Column(
          children: [
            StreamBuilder<Map<String, dynamic>?>(
              stream: FlutterBackgroundService().on('update'),
              builder: (context, snapshot) {
                if (!snapshot.hasData) {
                  return const Center(child: CircularProgressIndicator());
                }
                final data = snapshot.data!;
                String? device = data["device"];
                DateTime? date = DateTime.tryParse(data["current_date"]);
                return Column(
                  children: [Text(device ?? 'Unknown'), Text(date.toString())],
                );
              },
            ),
            ElevatedButton(
              child: const Text('Foreground Mode'),
              onPressed: () =>
                  FlutterBackgroundService().invoke('setAsForeground'),
            ),
            ElevatedButton(
              child: const Text('Background Mode'),
              onPressed: () =>
                  FlutterBackgroundService().invoke('setAsBackground'),
            ),
            ElevatedButton(
              child: Text(text),
              onPressed: () async {
                final service = FlutterBackgroundService();
                var isRunning = await service.isRunning();
                if (isRunning) {
                  service.invoke('stopService');
                } else {
                  service.startService();
                }
                setState(() {
                  text = isRunning ? 'Start Service' : 'Stop Service';
                });
              },
            ),
            const Expanded(child: LogView()),
          ],
        ),
      ),
    );
  }
}

class LogView extends StatefulWidget {
  const LogView({super.key});
  @override
  State<LogView> createState() => _LogViewState();
}

class _LogViewState extends State<LogView> {
  late final Timer timer;
  List<String> logs = [];
  @override
  void initState() {
    super.initState();
    timer = Timer.periodic(const Duration(seconds: 1), (timer) async {
      final SharedPreferences sp = await SharedPreferences.getInstance();
      await sp.reload();
      logs = sp.getStringList('log') ?? [];
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    timer.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView.builder(
      itemCount: logs.length,
      itemBuilder: (context, index) {
        final log = logs.elementAt(index);
        return Text(log);
      },
    );
  }
}

@pragma('vm:entry-point')
Future<bool> onIosBackground(ServiceInstance service) async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  SharedPreferences preferences = await SharedPreferences.getInstance();
  await preferences.reload();
  final log = preferences.getStringList('log') ?? <String>[];
  log.add(DateTime.now().toIso8601String());
  await preferences.setStringList('log', log);
  return true;
}

@pragma('vm:entry-point')
void onStart(ServiceInstance service) {
  if (service is AndroidServiceInstance) {
    service.on('setAsForeground').listen((event) {
      service.setAsForegroundService();
    });

    service.on('setAsBackground').listen((event) {
      service.setAsBackgroundService();
    });

    service.on('stopService').listen((event) {
      service.stopSelf();
    });
  }

  Timer.periodic(const Duration(seconds: 1), (timer) async {
    if (service is AndroidServiceInstance) {
      if (await service.isForegroundService()) {
        try {
          await service.setForegroundNotificationInfo(
            title: 'AWESOME SERVICE',
            content: 'Updated at ${DateTime.now()}',
          );
        } catch (_) {
          // Some Android versions/states can temporarily block foreground updates.
        }
      }
    }

    final deviceInfo = DeviceInfoPlugin();
    String device = 'Unknown';
    if (Platform.isAndroid) {
      final info = await deviceInfo.androidInfo;
      device = info.model;
    }

    final now = DateTime.now();
    final prefs = await SharedPreferences.getInstance();
    await prefs.reload();
    final log = prefs.getStringList('log') ?? <String>[];
    log.add(now.toIso8601String());
    await prefs.setStringList('log', log);

    service.invoke('update', {
      'current_date': now.toIso8601String(),
      'device': device,
    });
  });
}
