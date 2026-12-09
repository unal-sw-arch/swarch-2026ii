import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_admin/features/auth/login_page.dart';
import 'package:restaurante_admin/features/dashboard/admin_dashboard.dart';
import 'package:restaurante_admin/services/admin_api.dart';
import 'package:restaurante_admin/services/admin_realtime.dart';

class _FakeAdminRealtimeService extends AdminRealtimeService {
  _FakeAdminRealtimeService() : super('');

  final _controller = StreamController<AdminRealtimeMessage>.broadcast();
  int starts = 0;
  bool disposed = false;

  @override
  Stream<AdminRealtimeMessage> get messages => _controller.stream;

  @override
  Future<void> start() async {
    starts++;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
    await _controller.close();
  }

  void emit(AdminRealtimeMessage message) => _controller.add(message);
}

void main() {
  testWidgets('dashboard refreshes activities on operation realtime events', (
    tester,
  ) async {
    var loads = 0;
    final realtime = _FakeAdminRealtimeService();
    await tester.pumpWidget(
      MaterialApp(
        home: AdminDashboard(
          strings: AppStrings.fromLocale(const Locale('en')),
          onLogout: () {},
          realtime: realtime,
          loadActivities: (_) async {
            loads++;
            return const <AdminActivity>[];
          },
        ),
      ),
    );
    await tester.pump();

    expect(realtime.starts, 1);
    expect(loads, 0);

    realtime.emit(const AdminRealtimeMessage(type: 'order.created', hallId: 1));
    await tester.pump();
    await tester.pump();

    expect(loads, 1);

    realtime.emit(const AdminRealtimeMessage(type: 'table.updated', hallId: 1));
    await tester.pump();
    await tester.pump();

    expect(loads, 1);
  });

  testWidgets('dashboard disposes the realtime service with the state', (
    tester,
  ) async {
    final realtime = _FakeAdminRealtimeService();
    await tester.pumpWidget(
      MaterialApp(
        home: AdminDashboard(
          strings: AppStrings.fromLocale(const Locale('en')),
          onLogout: () {},
          realtime: realtime,
          loadActivities: (_) async => const <AdminActivity>[],
        ),
      ),
    );
    await tester.pump();

    await tester.pumpWidget(const SizedBox());
    await tester.pump();

    expect(realtime.disposed, isTrue);
  });
}
