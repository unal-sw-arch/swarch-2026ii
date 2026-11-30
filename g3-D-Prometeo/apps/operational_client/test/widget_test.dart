import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:restaurante_operational/features/auth/login_page.dart';
import 'package:restaurante_operational/main.dart';
import 'package:restaurante_operational/features/splash/splash_screen.dart';
import 'package:restaurante_operational/models/client_user.dart';
import 'package:restaurante_operational/utils/money.dart';

Future<void> completeChecksImmediately() async {}
Future<ClientSession?> restoreNoClientSession() async => null;

void main() {
  test('formats stored pesos directly with spaces', () {
    expect(formatPesos(1800), r'$1 800');
    expect(formatPesos(123400), r'$123 400');
  });
  testWidgets('splash waits until initial checks finish', (tester) async {
    final checks = Completer<void>();

    await tester.pumpWidget(
      MaterialApp(
        home: SplashScreen(
          strings: AppStrings.fromLocale(const Locale('en')),
          initialChecks: () => checks.future,
          restoreSession: restoreNoClientSession,
        ),
      ),
    );

    expect(find.byKey(const ValueKey('splash-logo')), findsOneWidget);
    expect(find.byType(LoginPage), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    expect(find.byType(LoginPage), findsNothing);

    checks.complete();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byType(LoginPage), findsOneWidget);
  });

  testWidgets('login form animates and toggles password visibility', (
    tester,
  ) async {
    await tester.pumpWidget(
      const RestaurantApp(
        initialChecks: completeChecksImmediately,
        restoreSession: restoreNoClientSession,
      ),
    );
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pumpAndSettle();

    expect(find.text('Welcome!'), findsOneWidget);
    expect(find.text('Username'), findsOneWidget);
    expect(find.text('Password'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'restaurant.user');
    await tester.pumpAndSettle();
    expect(find.text('restaurant.user'), findsOneWidget);

    final passwordField = find.byType(TextField).last;
    expect(tester.widget<TextField>(passwordField).obscureText, isTrue);

    await tester.tap(find.bySemanticsLabel('Show password'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(passwordField).obscureText, isFalse);
  });

  testWidgets('successful login keeps its fields while parent transitions', (
    tester,
  ) async {
    ClientSession? authenticatedSession;
    await tester.pumpWidget(
      MaterialApp(
        home: LoginPage(
          strings: AppStrings.fromLocale(const Locale('en')),
          authenticate: (username, password) async => ClientSession(
            token: 'employee-token',
            expiresAt: DateTime.utc(2026, 8, 31),
            user: const ClientUser(
              id: 7,
              fullName: 'Daniel Tellez',
              username: 'daniel',
              role: 'cashier',
            ),
          ),
          onAuthenticated: (session) => authenticatedSession = session,
        ),
      ),
    );

    await tester.enterText(find.byType(TextField).first, 'daniel');
    await tester.enterText(find.byType(TextField).last, 'a-secure-password');
    await tester.tap(find.text('Sign In'));
    await tester.pump();

    expect(authenticatedSession?.user.role, 'cashier');
    final fields = tester
        .widgetList<TextField>(find.byType(TextField))
        .toList();
    expect(fields.first.controller?.text, 'daniel');
    expect(fields.last.controller?.text, 'a-secure-password');
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
  });

  testWidgets('a reachable cloud service opens login', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SplashScreen(
          strings: AppStrings.fromLocale(const Locale('en')),
          initialChecks: completeChecksImmediately,
          restoreSession: restoreNoClientSession,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byType(LoginPage), findsOneWidget);
  });

  testWidgets('a valid stored session opens the home view and can log out', (
    tester,
  ) async {
    final session = ClientSession(
      token: 'stored-token',
      expiresAt: DateTime.now().add(const Duration(hours: 12)),
      user: const ClientUser(
        id: 7,
        fullName: 'Carlos Ruiz',
        username: 'carlos',
        role: 'waiter',
      ),
    );
    var logoutCalls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: SplashScreen(
          strings: AppStrings.fromLocale(const Locale('en')),
          initialChecks: completeChecksImmediately,
          restoreSession: () async => session,
          logout: (_) async => logoutCalls++,
          homeBuilder: (_, _, onLogout) => Scaffold(
            body: TextButton(
              key: const ValueKey('restored-session-logout'),
              onPressed: onLogout,
              child: const Text('Restored home'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));

    expect(find.text('Restored home'), findsOneWidget);
    expect(find.byType(LoginPage), findsNothing);
    await tester.tap(find.byKey(const ValueKey('restored-session-logout')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(logoutCalls, 1);
    expect(find.byType(LoginPage), findsOneWidget);
  });

  testWidgets('an unavailable cloud service exposes retry', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: SplashScreen(
          strings: AppStrings.fromLocale(const Locale('en')),
          initialChecks: () async => throw Exception('offline'),
          restoreSession: restoreNoClientSession,
        ),
      ),
    );

    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('cloud-unavailable')), findsOneWidget);
    expect(find.byKey(const ValueKey('retry-cloud-check')), findsOneWidget);
  });

  testWidgets('uses Spanish for a Spanish device locale', (tester) async {
    tester.binding.platformDispatcher.localeTestValue = const Locale('es');
    addTearDown(tester.binding.platformDispatcher.clearLocaleTestValue);

    await tester.pumpWidget(
      const RestaurantApp(
        initialChecks: completeChecksImmediately,
        restoreSession: restoreNoClientSession,
      ),
    );
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pumpAndSettle();

    expect(find.text('¡Bienvenido!'), findsOneWidget);
    expect(find.text('Usuario'), findsOneWidget);
    expect(find.text('Contraseña'), findsOneWidget);
    expect(find.text('Ingresar'), findsOneWidget);
    expect(find.bySemanticsLabel('Mostrar contraseña'), findsOneWidget);
  });

  testWidgets('falls back to English for unsupported locales', (tester) async {
    tester.binding.platformDispatcher.localeTestValue = const Locale('fr');
    addTearDown(tester.binding.platformDispatcher.clearLocaleTestValue);

    await tester.pumpWidget(
      const RestaurantApp(
        initialChecks: completeChecksImmediately,
        restoreSession: restoreNoClientSession,
      ),
    );
    await tester.pump(const Duration(milliseconds: 1500));
    await tester.pumpAndSettle();

    expect(find.text('Welcome!'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);
  });
}
