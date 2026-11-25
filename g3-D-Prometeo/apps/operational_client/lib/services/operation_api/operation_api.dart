/// Transporte de lecturas del dominio operación a través del gateway.
///
/// Solo lectura de salones y layout; no contiene UI, estado de aplicación ni
/// escrituras. Reutiliza la sesión y el DPoP de `device_auth`.
library;

import 'dart:convert';

import 'package:device_auth/device_auth.dart';
import 'package:http/http.dart' as http;

import '../client_auth_api.dart';

part 'client.dart';
part 'errors.dart';
part 'models.dart';
