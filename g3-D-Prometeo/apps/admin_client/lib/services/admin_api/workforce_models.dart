part of '../admin_api.dart';

class EmployeeAccount {
  const EmployeeAccount({
    required this.id,
    required this.fullName,
    required this.username,
    required this.role,
    this.active = true,
    this.roomIds = const [],
  });

  final int id;
  final String fullName;
  final String username;
  final String role;
  final bool active;
  final List<int> roomIds;

  EmployeeAccount copyWith({bool? active, List<int>? roomIds}) =>
      EmployeeAccount(
        id: id,
        fullName: fullName,
        username: username,
        role: role,
        active: active ?? this.active,
        roomIds: roomIds ?? this.roomIds,
      );

  factory EmployeeAccount.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final fullName = json['fullName'];
    final username = json['username'];
    final role = json['role'];
    final active = json['active'];
    final roomIds = json['roomIds'];
    if (id is! int ||
        fullName is! String ||
        username is! String ||
        role is! String ||
        (active != null && active is! bool) ||
        (roomIds != null && roomIds is! List)) {
      throw const AdminRegistrationException('INVALID_RESPONSE');
    }
    return EmployeeAccount(
      id: id,
      fullName: fullName,
      username: username,
      role: role,
      active: active as bool? ?? true,
      roomIds: (roomIds as List? ?? const []).whereType<int>().toList(
        growable: false,
      ),
    );
  }
}
