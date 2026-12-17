// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'users.dart';

/// Values of `UserRole`.
enum UserRole {
  admin('admin'),
  member('member'),
  guest('guest');

  const UserRole(this.value);

  /// The value stored in Firestore.
  final String value;

  /// Returns the member whose [value] is [value].
  static UserRole fromValue(String value) => values.firstWhere(
    (e) => e.value == value,
    orElse: () => throw ArgumentError.value(value, 'value', 'Not a UserRole'),
  );
}

/// Values of `UserSettingsTheme`.
enum UserSettingsTheme {
  light('light'),
  dark('dark'),
  system('system');

  const UserSettingsTheme(this.value);

  /// The value stored in Firestore.
  final String value;

  /// Returns the member whose [value] is [value].
  static UserSettingsTheme fromValue(String value) => values.firstWhere(
    (e) => e.value == value,
    orElse: () =>
        throw ArgumentError.value(value, 'value', 'Not a UserSettingsTheme'),
  );
}

class UserSettings {
  final bool notifications;
  final UserSettingsTheme? theme;

  /// Creates a [UserSettings].
  const UserSettings({required this.notifications, this.theme});

  /// Creates a [UserSettings] from a Firestore map.
  factory UserSettings.fromMap(Map<String, dynamic> map) => UserSettings(
    notifications: map['notifications'] as bool,
    theme: map['theme'] == null
        ? null
        : UserSettingsTheme.fromValue(map['theme'] as String),
  );

  /// Converts this object to a Firestore map.
  Map<String, dynamic> toMap([
    FirespecEncoder encoder = const FirespecEncoder(),
  ]) => <String, dynamic>{
    'notifications': notifications,
    if (theme != null) 'theme': theme?.value,
  };
}

/// Serialization of [User] to Firestore.
extension UserFirestoreExtension on User {
  /// Converts this object to a Firestore document map.
  ///
  /// The document ID is not included. [encoder] decides how
  /// timestamps, references, geopoints and bytes are written.
  Map<String, dynamic> toFirestore([
    FirespecEncoder encoder = const FirespecEncoder(),
  ]) => <String, dynamic>{
    'displayName': displayName,
    if (email != null) 'email': email,
    'role': role.value,
    if (age != null) 'age': age,
    'createdAt': encoder.encodeTimestamp(createdAt),
    if (lastLogin != null)
      'lastLogin': firespecNullable(
        lastLogin,
        (x0) => encoder.encodeTimestamp(x0),
      ),
    'team': encoder.encodeReference(team),
    'tags': tags,
    if (address != null) 'address': address?.toMap(encoder),
    if (avatar != null)
      'avatar': firespecNullable(avatar, (x0) => encoder.encodeBytes(x0)),
    if (settings != null) 'settings': settings?.toMap(encoder),
  };
}

User _$UserFromFirestore(Map<String, dynamic> map, String? id) => User(
  id: id ?? map['id'] as String,
  displayName: map['displayName'] as String,
  email: map['email'] as String?,
  role: UserRole.fromValue(map['role'] as String),
  age: (map['age'] as num?)?.toInt(),
  createdAt: firespecTimestamp(map['createdAt']),
  lastLogin: map['lastLogin'] == null
      ? null
      : firespecTimestamp(map['lastLogin']),
  team: firespecReference(map['team']),
  tags: <String>[for (final e0 in map['tags'] as List) e0 as String],
  address: map['address'] == null
      ? null
      : Address.fromMap(firespecMap(map['address'])),
  avatar: map['avatar'] == null ? null : firespecBytes(map['avatar']),
  settings: map['settings'] == null
      ? null
      : UserSettings.fromMap(firespecMap(map['settings'])),
);
