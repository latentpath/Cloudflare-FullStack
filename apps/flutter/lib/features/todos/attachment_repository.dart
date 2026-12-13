import 'dart:typed_data';

import 'package:dio/dio.dart';

final class Attachment {
  const Attachment({
    required this.id,
    required this.filename,
    required this.contentType,
    required this.size,
    required this.createdAt,
  });
  final String id;
  final String filename;
  final String contentType;
  final int size;
  final DateTime createdAt;

  factory Attachment.fromJson(Object? value) {
    if (value is! Map) throw const FormatException('Invalid attachment');
    final id = value['id'];
    final filename = value['filename'];
    final type = value['content_type'];
    final size = value['size'];
    final created = value['created_at'];
    if (id is! String ||
        filename is! String ||
        type is! String ||
        size is! int ||
        created is! String) {
      throw const FormatException('Invalid attachment');
    }
    return Attachment(
      id: id,
      filename: filename,
      contentType: type,
      size: size,
      createdAt: DateTime.parse(created),
    );
  }
}

final class AttachmentLimitException implements Exception {}

abstract interface class AttachmentRepository {
  Future<List<Attachment>> list(String todoId);
  Future<Attachment> upload(
    String todoId,
    String filename,
    String contentType,
    Uint8List bytes, {
    void Function(int, int)? onProgress,
  });
  Future<Uint8List> download(String todoId, String attachmentId);
  Future<void> delete(String todoId, String attachmentId);
}

final class FakeAttachmentRepository implements AttachmentRepository {
  final _items = <String, Map<String, (Attachment, Uint8List)>>{};
  int _next = 0;
  @override
  Future<List<Attachment>> list(String todoId) async =>
      (_items[todoId]?.values ?? []).map((entry) => entry.$1).toList();
  @override
  Future<Attachment> upload(
    String todoId,
    String filename,
    String contentType,
    Uint8List bytes, {
    void Function(int, int)? onProgress,
  }) async {
    final items = _items.putIfAbsent(todoId, () => {});
    if (items.length >= 3) throw AttachmentLimitException();
    if (bytes.isEmpty || bytes.length > 5 * 1024 * 1024) {
      throw const FormatException('Invalid file size');
    }
    final item = Attachment(
      id: '${_next++}',
      filename: filename,
      contentType: contentType,
      size: bytes.length,
      createdAt: DateTime.now().toUtc(),
    );
    items[item.id] = (item, Uint8List.fromList(bytes));
    onProgress?.call(bytes.length, bytes.length);
    return item;
  }

  @override
  Future<Uint8List> download(String todoId, String attachmentId) async {
    final data = _items[todoId]?[attachmentId];
    if (data == null) throw StateError('Attachment not found');
    return Uint8List.fromList(data.$2);
  }

  @override
  Future<void> delete(String todoId, String attachmentId) async {
    if (_items[todoId]?.remove(attachmentId) == null) {
      throw StateError('Attachment not found');
    }
  }
}

final class ApiAttachmentRepository implements AttachmentRepository {
  ApiAttachmentRepository(this._dio);
  final Dio _dio;
  String _path(String todoId) =>
      'api/v1/todos/${Uri.encodeComponent(todoId)}/attachments';
  @override
  Future<List<Attachment>> list(String todoId) async {
    final response = await _dio.get<Object?>(_path(todoId));
    final data = response.data;
    if (response.statusCode != 200 || data is! Map || data['data'] is! List) {
      throw const FormatException('Invalid attachment list');
    }
    return (data['data'] as List).map(Attachment.fromJson).toList();
  }

  @override
  Future<Attachment> upload(
    String todoId,
    String filename,
    String contentType,
    Uint8List bytes, {
    void Function(int, int)? onProgress,
  }) async {
    final data = FormData.fromMap({
      'file': MultipartFile.fromBytes(
        bytes,
        filename: filename,
        contentType: DioMediaType.parse(contentType),
      ),
    });
    try {
      final response = await _dio.post<Object?>(
        _path(todoId),
        data: data,
        onSendProgress: onProgress,
      );
      final object = response.data;
      if (response.statusCode != 201 || object is! Map) {
        throw const FormatException('Invalid attachment response');
      }
      return Attachment.fromJson(object['data']);
    } on DioException catch (error) {
      if (error.response?.statusCode == 409) throw AttachmentLimitException();
      rethrow;
    }
  }

  @override
  Future<Uint8List> download(String todoId, String attachmentId) async {
    final response = await _dio.get<List<int>>(
      '${_path(todoId)}/${Uri.encodeComponent(attachmentId)}',
      options: Options(responseType: ResponseType.bytes),
    );
    if (response.statusCode != 200 || response.data == null) {
      throw const FormatException('Invalid download');
    }
    return Uint8List.fromList(response.data!);
  }

  @override
  Future<void> delete(String todoId, String attachmentId) async {
    final response = await _dio.delete<Object?>(
      '${_path(todoId)}/${Uri.encodeComponent(attachmentId)}',
    );
    if (response.statusCode != 204) {
      throw const FormatException('Invalid deletion');
    }
  }
}
