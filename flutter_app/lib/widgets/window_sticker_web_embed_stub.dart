import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';

Widget buildWebWindowStickerEmbedImpl({
  required String vin,
  Uint8List? pdfBytes,
  String inlineServerUrl = '',
  String ipacketViewerUrl = '',
  double height = 680,
}) {
  return const SizedBox.shrink();
}

bool triggerWebPdfDownloadImpl({
  required Uint8List pdfBytes,
  required String fileName,
}) {
  return false;
}

Widget buildWebAutoCheckEmbedImpl({
  required String vin,
  String htmlContent = '',
  String inlineServerUrl = '',
  String reportUrl = '',
  double height = 740,
}) {
  return const SizedBox.shrink();
}

bool triggerWebFileDownloadImpl({
  required Uint8List bytes,
  required String fileName,
  String mimeType = 'text/html;charset=utf-8',
}) {
  return false;
}

bool triggerWebHtmlPrintImpl({
  required String htmlContent,
  required String title,
}) {
  return false;
}

