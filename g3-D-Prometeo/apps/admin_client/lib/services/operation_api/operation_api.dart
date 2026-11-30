/// Transporte del dominio operación a través del gateway.
///
/// Lecturas de salones y layout, más PATCH parciales de geometría de mesas y
/// paredes. No contiene UI ni estado de aplicación. Reutiliza la sesión y el
/// DPoP de `device_auth`.
library;

import 'dart:convert';

import 'package:device_auth/device_auth.dart';
import 'package:http/http.dart' as http;

import '../admin_identity.dart';

part 'client.dart';
part 'errors.dart';
part 'models.dart';
part 'order_models.dart';
