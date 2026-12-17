import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_admin/features/dashboard/employees/employees_page.dart';
import 'package:restaurante_admin/features/dashboard/halls/room_layout_models.dart';
import 'package:restaurante_admin/services/admin_api.dart';

void main() {
  const room = RoomSummary(
    id: 7,
    name: 'Terraza',
    tableCount: 0,
    orderCount: 0,
    totalSales: 0,
    averageSale: 0,
  );
  const employees = [
    EmployeeAccount(
      id: 1,
      fullName: 'Ana Torres',
      username: 'ana',
      role: 'waiter',
      roomIds: [7],
    ),
    EmployeeAccount(
      id: 2,
      fullName: 'Luis Pérez',
      username: 'luis',
      role: 'admin',
      active: false,
    ),
  ];

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: EmployeesPage(
            spanish: true,
            token: 'employee-token',
            loadEmployees: (_) async => employees,
            loadHalls: (_) async => const [room],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('employees page shows status and blocks inactive editing', (
    tester,
  ) async {
    await pumpPage(tester);

    expect(find.byKey(const ValueKey('employee-status-1')), findsOneWidget);
    expect(find.byKey(const ValueKey('employee-status-2')), findsOneWidget);
    expect(find.text('Activo'), findsOneWidget);
    expect(find.text('Inactivo'), findsOneWidget);
    expect(find.text('Eliminar'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('employee-row-2')));
    await tester.pumpAndSettle();
    expect(find.text('Editar empleado'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('employee-row-1')));
    await tester.pumpAndSettle();

    expect(find.text('Editar empleado'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('deactivate-employee-hint')),
      findsOneWidget,
    );
    expect(find.text('Desactivar'), findsOneWidget);
    expect(find.text('Eliminar'), findsNothing);
    expect(find.byIcon(Icons.delete_outline), findsNothing);
  });

  testWidgets('employee dialog offers only waiter and admin roles', (
    tester,
  ) async {
    await pumpPage(tester);

    await tester.tap(find.byKey(const ValueKey('add-employee')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('employee-name')), findsOneWidget);
    expect(find.byKey(const ValueKey('employee-password')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('employee-role')));
    await tester.pumpAndSettle();

    expect(find.text('waiter'), findsWidgets);
    expect(find.text('admin'), findsWidgets);
    expect(find.text('kitchen'), findsNothing);
    expect(find.text('cashier'), findsNothing);
    expect(find.text('manager'), findsNothing);

    await tester.tap(find.text('admin').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('close-employee-dialog')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('employee-name')), findsNothing);
  });
}
