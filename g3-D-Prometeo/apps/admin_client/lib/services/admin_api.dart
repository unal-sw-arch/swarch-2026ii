import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:device_auth/device_auth.dart';

import 'cloud_api.dart';
import 'admin_identity.dart';
import 'operation_api/operation_api.dart';
import 'reports_api/reports_api.dart';
import '../features/dashboard/halls/room_layout_models.dart';
import '../features/dashboard/menus/catalog_models.dart';

part 'admin_api/models.dart';
part 'admin_api/overview.dart';
part 'admin_api/workforce_models.dart';
part 'admin_api/catalog.dart';
part 'admin_api/halls.dart';
part 'admin_api/employees.dart';
part 'admin_api/authentication.dart';
