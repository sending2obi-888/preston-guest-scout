import 'dart:typed_data';
import 'package:material_ui/material_ui.dart';
import 'window_sticker_web_embed_stub.dart'
    if (dart.library.js_interop) 'window_sticker_web_embed_web.dart' as impl;

Widget buildWebWindowStickerEmbed({
  required String vin,
  Uint8List? pdfBytes,
  String inlineServerUrl = '',
  String ipacketViewerUrl = '',
  double height = 680,
}) =>
    impl.buildWebWindowStickerEmbedImpl(
      vin: vin,
      pdfBytes: pdfBytes,
      inlineServerUrl: inlineServerUrl,
      ipacketViewerUrl: ipacketViewerUrl,
      height: height,
    );

bool triggerWebPdfDownload({
  required Uint8List pdfBytes,
  required String fileName,
}) =>
    impl.triggerWebPdfDownloadImpl(
      pdfBytes: pdfBytes,
      fileName: fileName,
    );

Widget buildWebAutoCheckEmbed({
  required String vin,
  String htmlContent = '',
  String inlineServerUrl = '',
  String reportUrl = '',
  double height = 740,
}) =>
    impl.buildWebAutoCheckEmbedImpl(
      vin: vin,
      htmlContent: htmlContent,
      inlineServerUrl: inlineServerUrl,
      reportUrl: reportUrl,
      height: height,
    );

bool triggerWebFileDownload({
  required Uint8List bytes,
  required String fileName,
  String mimeType = 'text/html;charset=utf-8',
}) =>
    impl.triggerWebFileDownloadImpl(
      bytes: bytes,
      fileName: fileName,
      mimeType: mimeType,
    );

bool triggerWebHtmlPrint({
  required String htmlContent,
  required String title,
}) =>
    impl.triggerWebHtmlPrintImpl(
      htmlContent: htmlContent,
      title: title,
    );

