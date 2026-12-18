import 'package:equatable/equatable.dart';

class MediaModel extends Equatable {
  final String id;
  final String url;
  final String? thumbnailUrl;
  final String mediaType;
  final int sortOrder;
  final Map<String, dynamic>? metadata;
  final String? objectKey;
  final DateTime createdAt;

  const MediaModel({
    required this.id,
    required this.url,
    this.thumbnailUrl,
    required this.mediaType,
    this.sortOrder = 0,
    this.metadata,
    this.objectKey,
    required this.createdAt,
  });

  /// 从 JSON 创建 MediaModel
  /// 上传时记下的文件体积（字节）。老数据没有这个字段，返回 null。
  int? get sizeBytes => _metaInt('size_bytes');

  /// 视频的显示宽高（压缩时记录）。没有记录的老视频返回 null。
  int? get width => _metaInt('width');
  int? get height => _metaInt('height');

  /// 宽高比；拿不到尺寸时返回 null，由调用方决定兜底比例。
  double? get aspectRatio {
    final w = width;
    final h = height;
    if (w == null || h == null || w <= 0 || h <= 0) return null;
    return w / h;
  }

  int? _metaInt(String key) {
    final raw = metadata?[key];
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    if (raw is String) return int.tryParse(raw);
    return null;
  }

  factory MediaModel.fromJson(Map<String, dynamic> json) {
    return MediaModel(
      id: json['id'] ?? '',
      url: json['url'] ?? '',
      thumbnailUrl: json['thumbnail_url'],
      mediaType: json['media_type'] ?? 'image',
      sortOrder: json['sort_order'] ?? 0,
      metadata: json['metadata'] as Map<String, dynamic>?,
      objectKey: json['object_key'] as String?,
      createdAt: json['created_at'] != null
          ? DateTime.parse(json['created_at'])
          : DateTime.now(),
    );
  }

  /// 转换为 JSON
  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'url': url,
      'thumbnail_url': thumbnailUrl,
      'media_type': mediaType,
      'sort_order': sortOrder,
      'metadata': metadata,
      'object_key': objectKey,
      'created_at': createdAt.toIso8601String(),
    };
  }

  @override
  List<Object?> get props => [
    id,
    url,
    thumbnailUrl,
    mediaType,
    sortOrder,
    metadata,
    objectKey,
    createdAt,
  ];
}
