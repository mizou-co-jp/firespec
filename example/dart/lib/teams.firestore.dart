// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'teams.dart';

/// Serialization of [Team] to Firestore.
extension TeamFirestoreExtension on Team {
  /// Converts this object to a Firestore document map.
  ///
  /// The document ID is not included. [encoder] decides how
  /// timestamps, references, geopoints and bytes are written.
  Map<String, dynamic> toFirestore([
    FirespecEncoder encoder = const FirespecEncoder(),
  ]) => <String, dynamic>{
    'name': name,
    'members': [for (final e0 in members) encoder.encodeReference(e0)],
    'location': encoder.encodeGeoPoint(location),
    if (scores != null) 'scores': scores,
  };
}

Team _$TeamFromFirestore(Map<String, dynamic> map, String? id) => Team(
  id: id ?? map['id'] as String,
  name: map['name'] as String,
  members: <String>[
    for (final e0 in map['members'] as List) firespecReference(e0),
  ],
  location: firespecGeoPoint(map['location']),
  scores: map['scores'] == null
      ? null
      : <String, double>{
          for (final e0 in (map['scores'] as Map).entries)
            e0.key as String: (e0.value as num).toDouble(),
        },
);
