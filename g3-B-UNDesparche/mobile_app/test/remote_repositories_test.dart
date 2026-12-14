import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:dio/dio.dart';
import 'package:mobile_app/core/network/auth_interceptor.dart';
import 'package:mobile_app/core/network/dio_client.dart';
import 'package:mobile_app/core/network/api_endpoints.dart';
import 'package:mobile_app/core/services/notification_service.dart';
import 'package:mobile_app/core/error/failures.dart';
import 'package:mobile_app/features/events/data/repositories/http_events_repository.dart';

void main() {
  group('Pruebas de Red y Preparacion de API Gateway (Fase 5)', () {
    test('AuthInterceptor inyecta el token Bearer en los encabezados HTTP', () {
      final interceptor = AuthInterceptor();
      interceptor.setToken('jwt_test_token_123');

      final options = RequestOptions(path: '/events/');
      final handler = RequestInterceptorHandler();

      interceptor.onRequest(options, handler);

      expect(options.headers['Authorization'], equals('Bearer jwt_test_token_123'));
      expect(options.headers['Content-Type'], equals('application/json'));
      expect(options.headers['Accept'], equals('application/json'));
    });

    test('DioClient inicializa con la URL base del API Gateway', () {
      final client = DioClient();
      expect(client.dio.options.baseUrl, equals(ApiEndpoints.baseUrl));
      expect(client.dio.options.connectTimeout, equals(const Duration(seconds: 10)));
    });

    test('NotificationService emite eventos en su stream', () async {
      final service = NotificationService();

      unawaited(expectLater(
        service.onNotification,
        emits(contains('Alerta de prueba')),
      ));

      service.notifyEventChange(
        eventTitle: 'Alerta de prueba',
        changeDescription: 'Evento reprogramado',
      );
    });

    test('La suscripción muestra el tiempo del 429 y no reintenta automáticamente', () async {
      final dio = Dio(BaseOptions(baseUrl: 'http://example.test'));
      var postCount = 0;
      dio.interceptors.add(InterceptorsWrapper(
        onRequest: (options, handler) {
          if (options.method == 'GET') {
            handler.resolve(Response(
              requestOptions: options,
              statusCode: 200,
              data: {'id': '1', 'name': 'Evento', 'is_subscribed': false},
            ));
          } else {
            postCount++;
            handler.reject(DioException(
              requestOptions: options,
              response: Response(
                requestOptions: options,
                statusCode: 429,
                data: {'retry_after_seconds': 2},
              ),
            ));
          }
        },
      ));
      final repository = HttpEventsRepository(client: DioClient(customDio: dio));

      await expectLater(
        repository.toggleSubscription('1'),
        throwsA(isA<ServerEventsFailure>().having((e) => e.message, 'mensaje', contains('2 segundos'))),
      );
      expect(postCount, 1);
    });
  });
}
