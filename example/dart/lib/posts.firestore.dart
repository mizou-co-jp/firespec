// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'posts.dart';

class PostAttachmentsItem {
  final String url;
  final int? width;
  final int? height;

  /// Creates a [PostAttachmentsItem].
  const PostAttachmentsItem({required this.url, this.width, this.height});

  /// Creates a [PostAttachmentsItem] from a Firestore map.
  factory PostAttachmentsItem.fromMap(Map<String, dynamic> map) =>
      PostAttachmentsItem(
        url: map['url'] as String,
        width: (map['width'] as num?)?.toInt(),
        height: (map['height'] as num?)?.toInt(),
      );

  /// Converts this object to a Firestore map.
  Map<String, dynamic> toMap([
    FirespecEncoder encoder = const FirespecEncoder(),
  ]) => <String, dynamic>{
    'url': url,
    if (width != null) 'width': width,
    if (height != null) 'height': height,
  };
}

/// Serialization of [Post] to Firestore.
extension PostFirestoreExtension on Post {
  /// Converts this object to a Firestore document map.
  ///
  /// The document ID is not included. [encoder] decides how
  /// timestamps, references, geopoints and bytes are written.
  Map<String, dynamic> toFirestore([
    FirespecEncoder encoder = const FirespecEncoder(),
  ]) => <String, dynamic>{
    'title': title,
    'body': body,
    'publishedAt': encoder.encodeTimestamp(publishedAt),
    if (likes != null) 'likes': likes,
    if (attachments != null)
      'attachments': firespecNullable(
        attachments,
        (x0) => [for (final e1 in x0) e1.toMap(encoder)],
      ),
    if (metadata != null) 'metadata': metadata,
  };
}

Post _$PostFromFirestore(Map<String, dynamic> map, String? id) => Post(
  id: id ?? map['id'] as String,
  title: map['title'] as String,
  body: map['body'] as String,
  publishedAt: firespecTimestamp(map['publishedAt']),
  likes: (map['likes'] as num?)?.toInt(),
  attachments: map['attachments'] == null
      ? null
      : <PostAttachmentsItem>[
          for (final e0 in map['attachments'] as List)
            PostAttachmentsItem.fromMap(firespecMap(e0)),
        ],
  metadata: map['metadata'],
);
