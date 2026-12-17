/// Cliente WSS del contrato realtime para el cliente operativo.
///
/// Transporte únicamente: sin UI, sin estado de aplicación y sin paquetes
/// nuevos. Reutiliza la instalación, la clave y la sesión de `clientIdentity`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:device_auth/device_auth.dart';

import '../client_auth_api.dart';

part 'client.dart';
part 'errors.dart';
part 'models.dart';
