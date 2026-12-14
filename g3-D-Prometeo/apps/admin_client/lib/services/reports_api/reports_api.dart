/// Transporte de solo lectura del dominio reportes a través del gateway.
///
/// `summary` y `sales` del contrato v1. No contiene UI ni estado de
/// aplicación. Reutiliza la sesión y el DPoP de `adminIdentity`.
library;

import 'dart:convert';

import 'package:device_auth/device_auth.dart';
import 'package:http/http.dart' as http;

import '../admin_identity.dart';

part 'client.dart';
part 'errors.dart';
part 'models.dart';
