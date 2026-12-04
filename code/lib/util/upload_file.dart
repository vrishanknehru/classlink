import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';

/// Same limits as the server, so a bad file is refused before uploading.
const maxUploadBytes = 5 * 1024 * 1024;

const allowedExtensions = {
  'pdf', 'doc', 'docx', 'ppt', 'pptx', 'xls', 'xlsx', 'odt', 'txt', 'md',
  'csv', 'zip', 'png', 'jpg', 'jpeg', 'py', 'java', 'c', 'cpp', 'h', 'js',
  'ts', 'dart', 'ipynb', //
};

class PickedUpload {
  final String filename;
  final Uint8List bytes;
  const PickedUpload(this.filename, this.bytes);
}

/// The server's reason code for refusing this file, or null if it is fine.
String? uploadProblem(String filename, int length) {
  final dot = filename.lastIndexOf('.');
  if (dot <= 0 ||
      !allowedExtensions.contains(filename.substring(dot + 1).toLowerCase())) {
    return 'file_type_not_allowed';
  }
  if (length == 0) return 'file_empty';
  if (length > maxUploadBytes) return 'file_too_large';
  return null;
}

class UploadRefused implements Exception {
  final String code;
  const UploadRefused(this.code);
}

/// Let the user choose a file. Null when they cancel.
Future<PickedUpload?> pickUpload() async {
  final file = await openFile();
  if (file == null) return null;
  final problem = uploadProblem(file.name, await file.length());
  if (problem != null) throw UploadRefused(problem);
  return PickedUpload(file.name, await file.readAsBytes());
}
