import 'dart:convert';
import 'dart:io';

import 'package:biometric_attendance/workforce.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test(
    'Gateway polling links a JSON punch and deduplicates subsequent polls',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = Workforce(await SharedPreferences.getInstance());
      const deviceId = '0084';
      final timestamp = shiftDay(
        DateTime.now(),
        -1,
      ).add(const Duration(hours: 11, seconds: 17));
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        expect(request.method, 'GET');
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode([
            {
              'deviceUserId': deviceId,
              'timestamp': timestamp.toUtc().toIso8601String(),
              'direction': 'in',
            },
          ]),
        );
        await request.response.close();
      });

      await store.setGateway('http://127.0.0.1:${server.port}/punches');
      expect((await store.sync())?.added, 1);
      expect((await store.sync())?.duplicates, 1);
      expect(store.lastSync, isNotNull);
      expect(store.punches.last.time, timestamp);
      expect(store.punches.last.source, 'Gateway');
      expect(store.freshMachineScans(DateTime.now(), 0), isEmpty);
    },
  );
}
