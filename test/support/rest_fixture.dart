// REST API responses used by the pull tests, shaped like
// https://firebase.google.com/docs/firestore/reference/rest/v1/projects.databases.documents/list

const project = 'demo';
const root = 'projects/$project/databases/(default)/documents';

Map<String, Object?> s(String v) => {'stringValue': v};
Map<String, Object?> i(int v) => {'integerValue': '$v'};
Map<String, Object?> d(double v) => {'doubleValue': v};
Map<String, Object?> b(bool v) => {'booleanValue': v};
Map<String, Object?> ts(String v) => {'timestampValue': v};
Map<String, Object?> ref(String path) => {'referenceValue': '$root/$path'};
Map<String, Object?> geo(double lat, double lng) => {
  'geoPointValue': {'latitude': lat, 'longitude': lng},
};
Map<String, Object?> bytes(String base64) => {'bytesValue': base64};
const nul = {'nullValue': null};
Map<String, Object?> arr(List<Object?> values) => {
  'arrayValue': values.isEmpty ? <String, Object?>{} : {'values': values},
};
Map<String, Object?> map(Map<String, Object?> fields) => {
  'mapValue': fields.isEmpty ? <String, Object?>{} : {'fields': fields},
};

Map<String, Object?> doc(String path, Map<String, Object?> fields) => {
  'name': '$root/$path',
  'fields': fields,
  'createTime': '2026-01-01T00:00:00Z',
  'updateTime': '2026-01-01T00:00:00Z',
};

/// Documents per collection. Every Firestore value kind appears.
final documents = <String, List<Map<String, Object?>>>{
  'users': [
    doc('users/u1', {
      'displayName': s('Ada'),
      'role': s('admin'),
      'age': i(36),
      'score': d(1.5),
      'createdAt': ts('2026-01-02T03:04:05.123456Z'),
      'lastLogin': nul,
      'team': ref('teams/t1'),
      'avatar': bytes('AQID'),
      'tags': arr([s('a'), s('b')]),
      'profile': map({
        'bio': s('hi'),
        'links': arr([s('x')]),
      }),
      'history': arr([ts('2026-01-01T00:00:00Z'), nul]),
    }),
    doc('users/u2', {
      'displayName': s('Bob'),
      'role': s('member'),
      'score': d(2.0),
      'createdAt': ts('2026-02-03T00:00:00Z'),
      'lastLogin': ts('2026-03-04T05:06:07Z'),
      'team': ref('teams/t2'),
      'tags': arr([]),
      'profile': map({'bio': s('yo')}),
      'history': arr([]),
    }),
    doc('users/u3', {
      'displayName': s('Cy'),
      'role': s('member'),
      'score': d(0.25),
      'createdAt': ts('2026-04-05T00:00:00Z'),
      'lastLogin': nul,
      'team': ref('teams/t1'),
      'tags': arr([s('c')]),
      'profile': map({}),
      'history': arr([ts('2026-02-01T00:00:00Z')]),
    }),
  ],
  'teams': [
    doc('teams/t1', {
      'name': s('Core'),
      'location': geo(35.68, 139.76),
      'members': arr([ref('users/u1'), ref('users/u3')]),
      'scores': map({for (var n = 0; n < 25; n++) 'k$n': i(n)}),
    }),
    doc('teams/t2', {
      'name': s('Edge'),
      'location': geo(-33.86, 151.2),
      'members': arr([ref('users/u2')]),
      'scores': map({'q1': i(7)}),
    }),
  ],
};

/// Pages of `documents`, two documents per page.
Future<Map<String, Object?>> fakeSend(
  String method,
  Uri url, {
  Map<String, Object?>? body,
}) async {
  final docsPrefix = '/v1/$root';
  if (method == 'POST' && url.path == '$docsPrefix:listCollectionIds') {
    return {'collectionIds': documents.keys.toList()};
  }
  if (method == 'GET' && url.path.startsWith('$docsPrefix/')) {
    final collection = url.path.substring(docsPrefix.length + 1);
    final all = documents[collection] ?? const [];
    final start = int.parse(url.queryParameters['pageToken'] ?? '0');
    final size = int.parse(url.queryParameters['pageSize']!);
    final end = (start + (size < 2 ? size : 2)).clamp(0, all.length);
    return {
      'documents': all.sublist(start, end),
      if (end < all.length) 'nextPageToken': '$end',
    };
  }
  throw StateError('Unexpected request: $method $url');
}
