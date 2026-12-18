import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../services/autocheck_service.dart';
import '../services/window_sticker_service.dart';
import '../widgets/copyable_identifier_badge.dart';
import '../widgets/window_sticker_web_embed.dart';
import 'vin_recall_screen.dart';
import 'window_sticker_screen.dart';

class AutoCheckScreen extends StatefulWidget {
  final SystemStatus status;
  final VoidCallback? onOpenSettings;
  final String? initialQuery;
  final bool autoPullOnInit;

  const AutoCheckScreen({
    super.key,
    this.status = const SystemStatus(),
    this.onOpenSettings,
    this.initialQuery,
    this.autoPullOnInit = false,
  });

  @override
  State<AutoCheckScreen> createState() => _AutoCheckScreenState();
}

class _AutoCheckScreenState extends State<AutoCheckScreen> {
  late final TextEditingController _queryController;
  bool _isPulling = false;
  bool _isDownloading = false;
  String? _errorMessage;
  AutoCheckReportResult? _result;
  Uint8List? _pdfBytes;
  List<Uint8List> _androidRenderedPages = const [];
  bool _renderingAndroidPages = false;

  String _portalUrl = AutoCheckService.ipacketPortalUrl;
  String _accountEmail = AutoCheckService.defaultUsername;
  List<RecentAutoCheckEntry> _recentReports = const [];

  @override
  void initState() {
    super.initState();
    final initQ = (widget.initialQuery ?? '').trim();
    _queryController = TextEditingController(text: initQ);
    _queryController.addListener(_onQueryChanged);
    unawaited(_loadRecentReports());
    if (widget.autoPullOnInit && initQ.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _runAutoCheckPull();
      });
    }
  }

  @override
  void dispose() {
    _queryController.removeListener(_onQueryChanged);
    _queryController.dispose();
    super.dispose();
  }

  void _onQueryChanged() {
    if (!mounted) return;
    setState(() {
      if (_errorMessage != null) _errorMessage = null;
    });
  }

  Future<void> _loadRecentReports() async {
    try {
      final info = await ApiService.fetchRecentAutoCheckReports();
      if (!mounted) return;
      setState(() {
        _portalUrl = info.portalUrl;
        _accountEmail = info.accountEmail;
        _recentReports = info.recent;
      });
    } catch (_) {}
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = (data?.text ?? '').trim();
    if (raw.isEmpty || !mounted) return;
    final check = AutoCheckService.validateAndNormalizeInput(raw);
    final nextText = check.cleanQuery.isNotEmpty ? check.cleanQuery : raw;
    _queryController.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
  }

  Future<void> _runAutoCheckPull([String? overrideQuery]) async {
    if (_isPulling) return;
    final rawInput = (overrideQuery ?? _queryController.text).trim();
    final check = AutoCheckService.validateAndNormalizeInput(rawInput);
    if (!check.valid) {
      setState(() {
        _errorMessage = check.error;
      });
      return;
    }

    if (_queryController.text.trim() != check.cleanQuery) {
      _queryController.value = TextEditingValue(
        text: check.cleanQuery,
        selection: TextSelection.collapsed(offset: check.cleanQuery.length),
      );
    }

    FocusScope.of(context).unfocus();
    setState(() {
      _isPulling = true;
      _errorMessage = null;
    });

    try {
      final response = await ApiService.pullAutoCheckReport(check.cleanQuery);
      if (!mounted) return;

      Uint8List? decodedPdf;
      if (response.result.pdfBase64.isNotEmpty) {
        try {
          decodedPdf = base64Decode(response.result.pdfBase64);
        } catch (_) {
          decodedPdf = null;
        }
      }

      setState(() {
        _result = response.result;
        _pdfBytes = decodedPdf;
        _androidRenderedPages = const [];
        _recentReports = response.recent;
        _accountEmail = response.result.accountEmail;
        _isPulling = false;
      });

      if (!kIsWeb) {
        unawaited(_prepareAndroidPdfPreview(response.result, decodedPdf));
      }
    } catch (err) {
      if (!mounted) return;
      setState(() {
        _errorMessage =
            err.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
        _isPulling = false;
      });
    }
  }

  Future<void> _prepareAndroidPdfPreview(
    AutoCheckReportResult report,
    Uint8List? initialPdf,
  ) async {
    setState(() => _renderingAndroidPages = true);
    try {
      var pdfBytes = initialPdf;
      if ((pdfBytes == null || pdfBytes.isEmpty) &&
          report.reportHtml.trim().isNotEmpty) {
        final generated =
            await AutoCheckService.convertHtmlToPdfOnAndroid(report.reportHtml);
        if (generated.isNotEmpty) {
          pdfBytes = generated;
        }
      }
      List<Uint8List> pages = const [];
      if (pdfBytes != null && pdfBytes.isNotEmpty) {
        pages = await WindowStickerService.renderPdfPagesOnAndroid(
          pdfBytes,
          maxPages: 8,
        );
      }
      if (!mounted) return;
      setState(() {
        if (pdfBytes != null && pdfBytes.isNotEmpty) {
          _pdfBytes = pdfBytes;
        }
        _androidRenderedPages = pages;
        _renderingAndroidPages = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _renderingAndroidPages = false);
    }
  }

  String _cleanReportFileBase(AutoCheckReportResult result) {
    if (result.vin.trim().isNotEmpty) return 'AutoCheck-${result.vin.trim()}';
    if (result.stockNumber.trim().isNotEmpty) {
      return 'AutoCheck-${result.stockNumber.trim().toUpperCase()}';
    }
    return 'AutoCheck-Report';
  }

  Future<void> _downloadAutoCheckReport(AutoCheckReportResult result) async {
    if (_isDownloading) return;
    setState(() => _isDownloading = true);
    try {
      final baseName = _cleanReportFileBase(result);

      if (kIsWeb) {
        if (_pdfBytes != null && _pdfBytes!.isNotEmpty) {
          final pdfName = '$baseName.pdf';
          final ok = triggerWebFileDownload(
            bytes: _pdfBytes!,
            fileName: pdfName,
            mimeType: 'application/pdf',
          );
          if (ok) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Downloading $pdfName...')),
              );
            }
            return;
          }
        }
        if (result.reportHtml.trim().isNotEmpty) {
          final htmlName =
              result.fileName.isNotEmpty ? result.fileName : '$baseName.html';
          final htmlBytes = Uint8List.fromList(utf8.encode(result.reportHtml));
          final ok = triggerWebFileDownload(
            bytes: htmlBytes,
            fileName: htmlName,
            mimeType: 'text/html;charset=utf-8',
          );
          if (ok) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text('Downloading $htmlName...')),
              );
            }
            return;
          }
        }
      } else {
        // Android / Googlebook: prefer saving genuine multi-page PDF to Downloads,
        // falling back cleanly to standalone HTML download if WebView PDF bytes aren't available.
        var pdfBytes = _pdfBytes;
        if ((pdfBytes == null || pdfBytes.isEmpty) &&
            result.reportHtml.trim().isNotEmpty) {
          final converted = await AutoCheckService.convertHtmlToPdfOnAndroid(
            result.reportHtml,
          );
          if (converted.isNotEmpty) {
            pdfBytes = converted;
            if (mounted) {
              setState(() => _pdfBytes = converted);
            }
          }
        }

        if (pdfBytes != null && pdfBytes.isNotEmpty) {
          final pdfName = '$baseName.pdf';
          final saved = await AutoCheckService.saveFileToDownloadsOnAndroid(
            bytes: pdfBytes,
            fileName: pdfName,
            mimeType: 'application/pdf',
          );
          if (saved.ok) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Saved $pdfName to ${saved.displayPath}'),
                ),
              );
            }
            return;
          }
        }

        if (result.reportHtml.trim().isNotEmpty) {
          final htmlName =
              result.fileName.isNotEmpty ? result.fileName : '$baseName.html';
          final htmlBytes = Uint8List.fromList(utf8.encode(result.reportHtml));
          final saved = await AutoCheckService.saveFileToDownloadsOnAndroid(
            bytes: htmlBytes,
            fileName: htmlName,
            mimeType: 'text/html',
          );
          if (saved.ok) {
            if (mounted) {
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Saved $htmlName to ${saved.displayPath}'),
                ),
              );
            }
            return;
          }
        }
      }

      // Final fallback: open server download endpoint or live Auto iPacket report URL
      final fallbackUrl = result.inlineServerReportUrl.isNotEmpty
          ? '${result.inlineServerReportUrl}?download=1'
          : result.reportUrl;
      if (fallbackUrl.isNotEmpty) {
        final uri = Uri.tryParse(fallbackUrl);
        if (uri != null) {
          final launched =
              await launchUrl(uri, mode: LaunchMode.externalApplication);
          if (launched) return;
        }
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Prepared ${_cleanReportFileBase(result)} report for download.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isDownloading = false);
      }
    }
  }

  Future<void> _printOrSaveAsPdf(AutoCheckReportResult result) async {
    final title =
        'AutoCheck - ${result.displayTitle}${result.vin.isNotEmpty ? ' (${result.vin})' : ''}';
    if (kIsWeb && result.reportHtml.trim().isNotEmpty) {
      final ok = triggerWebHtmlPrint(
        htmlContent: result.reportHtml,
        title: title,
      );
      if (ok) return;
    } else if (!kIsWeb && result.reportHtml.trim().isNotEmpty) {
      final ok = await AutoCheckService.printHtmlReportOnAndroid(
        htmlContent: result.reportHtml,
        jobName: _cleanReportFileBase(result),
      );
      if (ok) return;
    }
    await _downloadAutoCheckReport(result);
  }

  Future<void> _openExternalUrl(String urlStr) async {
    if (urlStr.trim().isEmpty) return;
    final uri = Uri.tryParse(urlStr.trim());
    if (uri == null) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  void _openWindowSticker(String vin) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text('Window Sticker • $vin')),
          body: WindowStickerScreen(
            status: widget.status,
            onOpenSettings: widget.onOpenSettings,
            initialVin: vin,
            autoPullOnInit: true,
          ),
        ),
      ),
    );
  }

  void _openNhtsaRecallCheck(String vin) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => Scaffold(
          appBar: AppBar(title: Text('NHTSA Recall Check • $vin')),
          body: VinRecallScreen(
            status: widget.status,
            onOpenSettings: widget.onOpenSettings,
            initialVin: vin,
            autoCheckOnInit: true,
          ),
        ),
      ),
    );
  }

  Future<void> _openCredentialsDialog() async {
    final userCtrl = TextEditingController(text: _accountEmail);
    final passCtrl =
        TextEditingController(text: AutoCheckService.defaultPassword);
    bool obscure = true;
    bool saving = false;
    String? dialogError;

    await showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              title: const Row(
                children: [
                  Icon(Icons.vpn_key_outlined),
                  SizedBox(width: 10),
                  Expanded(
                    child: Text('Auto iPacket Account Credentials'),
                  ),
                ],
              ),
              content: SizedBox(
                width: 440,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Used to sign in to $_portalUrl for both AutoCheck History Reports and OEM Window Stickers.',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 16),
                    TextField(
                      controller: userCtrl,
                      keyboardType: TextInputType.emailAddress,
                      decoration: const InputDecoration(
                        labelText: 'Auto iPacket Email / Username',
                        prefixIcon: Icon(Icons.alternate_email),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: passCtrl,
                      obscureText: obscure,
                      decoration: InputDecoration(
                        labelText: 'Auto iPacket Password',
                        prefixIcon: const Icon(Icons.lock_outline),
                        border: const OutlineInputBorder(),
                        suffixIcon: IconButton(
                          onPressed: () =>
                              setDialogState(() => obscure = !obscure),
                          icon: Icon(
                            obscure ? Icons.visibility : Icons.visibility_off,
                          ),
                        ),
                      ),
                    ),
                    if (dialogError != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        dialogError!,
                        style: TextStyle(
                          color: Theme.of(ctx).colorScheme.error,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: saving ? null : () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Cancel'),
                ),
                FilledButton.icon(
                  onPressed: saving
                      ? null
                      : () async {
                          final nextUser = userCtrl.text.trim();
                          final nextPass = passCtrl.text;
                          if (nextUser.isEmpty || nextPass.isEmpty) {
                            setDialogState(() {
                              dialogError =
                                  'Both username and password are required.';
                            });
                            return;
                          }
                          setDialogState(() {
                            saving = true;
                            dialogError = null;
                          });
                          try {
                            final saved =
                                await ApiService.saveStickerPullCredentials(
                              username: nextUser,
                              password: nextPass,
                            );
                            if (!mounted) return;
                            setState(() => _accountEmail = saved.username);
                            if (dialogCtx.mounted) {
                              Navigator.of(dialogCtx).pop();
                            }
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  'Auto iPacket credentials updated (${saved.username}).',
                                ),
                              ),
                            );
                          } catch (e) {
                            setDialogState(() {
                              saving = false;
                              dialogError = e
                                  .toString()
                                  .replaceFirst(RegExp(r'^Exception:\s*'), '');
                            });
                          }
                        },
                  icon: const Icon(Icons.save_outlined, size: 18),
                  label: Text(saving ? 'Saving...' : 'Save Credentials'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final rawInput = _queryController.text.trim();

    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 36),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1080),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // 1. Header & VIN / Stock # Search Card
              Card(
                elevation: 0,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20),
                  side: BorderSide(color: scheme.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 12,
                        runSpacing: 10,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(10),
                                decoration: BoxDecoration(
                                  color: scheme.primaryContainer,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Icon(
                                  Icons.history_edu_rounded,
                                  color: scheme.onPrimaryContainer,
                                  size: 24,
                                ),
                              ),
                              const SizedBox(width: 12),
                              Flexible(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'AutoCheck Vehicle History Report',
                                      style: textTheme.titleLarge?.copyWith(
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      'Powered by Auto iPacket (dpapp.autoipacket.com) + Gemini — Enter any VIN or Stock Number',
                                      style: textTheme.bodySmall?.copyWith(
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              ActionChip(
                                key: const ValueKey(
                                  'autocheck_credentials_button',
                                ),
                                avatar: Icon(
                                  Icons.verified_user_outlined,
                                  size: 16,
                                  color: scheme.primary,
                                ),
                                label: Text(
                                  'iPacket: $_accountEmail',
                                  overflow: TextOverflow.ellipsis,
                                ),
                                onPressed: _openCredentialsDialog,
                              ),
                              OutlinedButton.icon(
                                onPressed: () => _openExternalUrl(_portalUrl),
                                icon: const Icon(Icons.open_in_new, size: 16),
                                label: const Text('Open iPacket'),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final wide = constraints.maxWidth >= 600;
                          final inputField = TextField(
                            key: const ValueKey('autocheck_vin_stock_input'),
                            controller: _queryController,
                            textCapitalization: TextCapitalization.characters,
                            onSubmitted: (_) => _runAutoCheckPull(),
                            decoration: InputDecoration(
                              labelText: 'Enter 17-Character VIN or Stock Number',
                              hintText:
                                  'e.g. LZ681B, F260104, or 1FTER4LR0SLE06844',
                              prefixIcon: const Icon(Icons.tag_rounded),
                              border: const OutlineInputBorder(),
                              suffixIcon: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    key: const ValueKey(
                                      'autocheck_paste_button',
                                    ),
                                    tooltip: 'Paste VIN or Stock #',
                                    onPressed: _isPulling
                                        ? null
                                        : _pasteFromClipboard,
                                    icon: const Icon(
                                      Icons.content_paste_rounded,
                                      size: 19,
                                    ),
                                  ),
                                  if (rawInput.isNotEmpty)
                                    IconButton(
                                      key: const ValueKey(
                                        'autocheck_clear_button',
                                      ),
                                      tooltip: 'Clear Input',
                                      onPressed: _isPulling
                                          ? null
                                          : () {
                                              _queryController.clear();
                                              setState(() {
                                                _errorMessage = null;
                                              });
                                            },
                                      icon: const Icon(
                                        Icons.clear_rounded,
                                        size: 19,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          );

                          final pullButton = SizedBox(
                            height: 54,
                            child: FilledButton.icon(
                              key: const ValueKey(
                                'pull_autocheck_report_button',
                              ),
                              onPressed:
                                  _isPulling ? null : () => _runAutoCheckPull(),
                              icon: _isPulling
                                  ? const SizedBox(
                                      width: 18,
                                      height: 18,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2.2,
                                      ),
                                    )
                                  : const Icon(Icons.fact_check_rounded),
                              label: Text(
                                _isPulling
                                    ? 'Retrieving AutoCheck...'
                                    : 'Pull AutoCheck Report',
                                style: const TextStyle(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          );

                          if (wide) {
                            return Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Expanded(child: inputField),
                                const SizedBox(width: 12),
                                pullButton,
                              ],
                            );
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              inputField,
                              const SizedBox(height: 12),
                              pullButton,
                            ],
                          );
                        },
                      ),

                      if (_errorMessage != null) ...[
                        const SizedBox(height: 14),
                        Container(
                          key: const ValueKey('autocheck_error_banner'),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color:
                                scheme.errorContainer.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.error_outline_rounded,
                                color: scheme.error,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  _errorMessage!,
                                  style: textTheme.bodyMedium?.copyWith(
                                    color: scheme.onErrorContainer,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],

                      if (_recentReports.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        Text(
                          'Recent AutoCheck History Reports',
                          style: textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: _recentReports.take(10).map((entry) {
                            final idKey = entry.vin.isNotEmpty
                                ? entry.vin
                                : entry.stockNumber;
                            final chipLabelParts = <String>[
                              entry.displayTitle,
                              if (entry.stockNumber.isNotEmpty)
                                '#${entry.stockNumber}'
                              else if (entry.vin.length >= 8)
                                '...${entry.vin.substring(entry.vin.length - 8)}',
                              if (entry.autoCheckScore != null)
                                'Score ${entry.autoCheckScore}',
                            ];
                            return ActionChip(
                              key: ValueKey('recent_autocheck_chip_$idKey'),
                              avatar: Icon(
                                Icons.history_rounded,
                                size: 16,
                                color: scheme.primary,
                              ),
                              label: Text(
                                chipLabelParts.join(' • '),
                                overflow: TextOverflow.ellipsis,
                              ),
                              onPressed: _isPulling
                                  ? null
                                  : () => _runAutoCheckPull(
                                        entry.vin.isNotEmpty
                                            ? entry.vin
                                            : entry.stockNumber,
                                      ),
                            );
                          }).toList(),
                        ),
                      ],
                    ],
                  ),
                ),
              ),

              if (_isPulling) ...[
                const SizedBox(height: 16),
                Card(
                  elevation: 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: BorderSide(color: scheme.outlineVariant),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(22),
                    child: Row(
                      children: [
                        const SizedBox(
                          width: 26,
                          height: 26,
                          child: CircularProgressIndicator(strokeWidth: 2.6),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Text(
                            'Authenticating with Auto iPacket and retrieving the official Experian AutoCheck History Report for ${_queryController.text.trim()}...',
                            style: textTheme.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],

              if (!_isPulling && _result != null) ...[
                const SizedBox(height: 16),
                _buildAutoCheckResultView(_result!, scheme, textTheme),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAutoCheckResultView(
    AutoCheckReportResult res,
    ColorScheme scheme,
    TextTheme textTheme,
  ) {
    final currencyFmt = NumberFormat.currency(symbol: '\$', decimalDigits: 0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // A. Vehicle Header & Download Toolbar Card
        Card(
          key: const ValueKey('autocheck_result_header_card'),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(
              color: scheme.primary.withValues(alpha: 0.35),
              width: 1.3,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFE6F4EA),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        'Official Auto iPacket AutoCheck Report',
                        style: textTheme.labelSmall?.copyWith(
                          color: const Color(0xFF0F5223),
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    if (res.condition.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          res.condition,
                          style: textTheme.labelSmall?.copyWith(
                            color: scheme.onSecondaryContainer,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    if (res.storeName.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          res.storeName,
                          style: textTheme.labelSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    if (res.buybackProtectionEligible)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF146C2E),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          'AutoCheck Buyback Protection Eligible',
                          style: textTheme.labelSmall?.copyWith(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 14,
                  runSpacing: 6,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      res.displayTitle,
                      style: textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (res.price != null && res.price! > 0)
                      Text(
                        currencyFmt.format(res.price),
                        style: textTheme.titleLarge?.copyWith(
                          color: scheme.primary,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (res.vin.isNotEmpty) CopyableIdentifierBadge.vin(res.vin),
                    if (res.stockNumber.isNotEmpty)
                      CopyableIdentifierBadge.stock(res.stockNumber),
                    if (res.reportRunAt.isNotEmpty)
                      Text(
                        'Report Run: ${res.reportRunAt}',
                        style: textTheme.bodySmall?.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 16),

                // Primary Download & Cross-Tool Buttons
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    FilledButton.icon(
                      key: const ValueKey('download_autocheck_report_button'),
                      onPressed: _isDownloading
                          ? null
                          : () => _downloadAutoCheckReport(res),
                      icon: _isDownloading
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.download_rounded, size: 19),
                      label: Text(
                        _isDownloading
                            ? 'Downloading...'
                            : 'Download AutoCheck Report',
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                    ),
                    FilledButton.tonalIcon(
                      key: const ValueKey('print_autocheck_pdf_button'),
                      onPressed: () => _printOrSaveAsPdf(res),
                      icon: const Icon(Icons.picture_as_pdf_outlined, size: 18),
                      label: const Text('Save / Print as PDF'),
                    ),
                    if (res.reportUrl.isNotEmpty)
                      OutlinedButton.icon(
                        key: const ValueKey('open_ipacket_autocheck_url_button'),
                        onPressed: () => _openExternalUrl(res.reportUrl),
                        icon: const Icon(Icons.open_in_new, size: 17),
                        label: const Text('Open Live iPacket Report'),
                      ),
                    if (res.vin.length == 17)
                      OutlinedButton.icon(
                        key: const ValueKey(
                          'autocheck_open_window_sticker_button',
                        ),
                        onPressed: () => _openWindowSticker(res.vin),
                        icon: const Icon(Icons.receipt_long_outlined, size: 17),
                        label: const Text('Pull Window Sticker'),
                      ),
                    if (res.vin.length == 17)
                      OutlinedButton.icon(
                        key: const ValueKey('autocheck_open_recalls_button'),
                        onPressed: () => _openNhtsaRecallCheck(res.vin),
                        icon: const Icon(
                          Icons.verified_user_outlined,
                          size: 17,
                        ),
                        label: const Text('Check NHTSA Recalls'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),

        const SizedBox(height: 14),

        // B. AutoCheck Score, Ownership, Title & Accident KPI Summary Card
        Card(
          key: const ValueKey('autocheck_kpi_summary_card'),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: scheme.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _buildKpiTile(
                      scheme: scheme,
                      textTheme: textTheme,
                      icon: Icons.speed_rounded,
                      label: 'AutoCheck Score',
                      value: res.autoCheckScore != null
                          ? '${res.autoCheckScore} / 100'
                          : 'Verified Report',
                      subtitle: (res.similarScoreMin != null &&
                              res.similarScoreMax != null)
                          ? 'Similar Vehicles: ${res.similarScoreMin}–${res.similarScoreMax}'
                          : (res.fiveYearOutlookPercent != null
                              ? '${res.fiveYearOutlookPercent}% 5-Yr Road Outlook'
                              : 'Experian AutoCheck'),
                      positive: true,
                    ),
                    _buildKpiTile(
                      scheme: scheme,
                      textTheme: textTheme,
                      icon: res.hasCleanTitle
                          ? Icons.verified_rounded
                          : Icons.warning_amber_rounded,
                      label: 'State Title Brand',
                      value: res.titleBrandStatus,
                      subtitle: res.buybackProtectionEligible
                          ? 'Buyback Protection Eligible'
                          : 'Title Brand Check',
                      positive: res.hasCleanTitle,
                    ),
                    _buildKpiTile(
                      scheme: scheme,
                      textTheme: textTheme,
                      icon: res.hasCleanAccidentHistory
                          ? Icons.shield_outlined
                          : Icons.car_crash_outlined,
                      label: 'Accident & Damage',
                      value: res.accidentDamageStatus,
                      subtitle: 'Open Recalls: ${res.openRecallStatus}',
                      positive: res.hasCleanAccidentHistory,
                    ),
                    _buildKpiTile(
                      scheme: scheme,
                      textTheme: textTheme,
                      icon: Icons.people_alt_outlined,
                      label: 'Owners & Odometer',
                      value: res.ownerCount != null
                          ? '${res.ownerCount} Owner${res.ownerCount == 1 ? '' : 's'}'
                          : (res.vehicleUsage.isNotEmpty
                              ? res.vehicleUsage
                              : 'History Verified'),
                      subtitle: res.lastReportedOdometer.isNotEmpty
                          ? 'Last Odo: ${res.lastReportedOdometer}'
                          : (res.mileage != null && res.mileage! > 0
                              ? '${NumberFormat.decimalPattern().format(res.mileage)} mi'
                              : 'Odometer: ${res.odometerStatus}'),
                      positive: true,
                    ),
                  ],
                ),
                if (res.salesSummary.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Container(
                    padding: const EdgeInsets.all(13),
                    decoration: BoxDecoration(
                      color: scheme.primaryContainer.withValues(alpha: 0.35),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: scheme.primary.withValues(alpha: 0.2),
                      ),
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.auto_awesome,
                          size: 18,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            res.salesSummary,
                            style: textTheme.bodyMedium?.copyWith(height: 1.4),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),

        if (res.atAGlanceChecks.isNotEmpty) ...[
          const SizedBox(height: 14),
          Card(
            key: const ValueKey('autocheck_at_a_glance_card'),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: scheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Vehicle History at a Glance',
                    style: textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    children: res.atAGlanceChecks.map((item) {
                      return Container(
                        width: 315,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: item.passed
                              ? const Color(0xFFE6F4EA).withValues(alpha: 0.5)
                              : const Color(0xFFFFF4E5),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: item.passed
                                ? const Color(0xFF146C2E).withValues(alpha: 0.3)
                                : const Color(0xFFB06000)
                                    .withValues(alpha: 0.35),
                          ),
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              item.passed
                                  ? Icons.check_circle_rounded
                                  : Icons.warning_amber_rounded,
                              size: 18,
                              color: item.passed
                                  ? const Color(0xFF146C2E)
                                  : const Color(0xFFB06000),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    item.category,
                                    style: textTheme.labelMedium?.copyWith(
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    item.status,
                                    style: textTheme.bodySmall?.copyWith(
                                      color: scheme.onSurfaceVariant,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ],
              ),
            ),
          ),
        ],

        const SizedBox(height: 14),

        // C. Inline Full AutoCheck Report Viewer & Chronological Event Log
        Card(
          key: const ValueKey('autocheck_inline_viewer_card'),
          elevation: 0,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: scheme.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.article_outlined,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Full Experian AutoCheck History Report',
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    TextButton.icon(
                      onPressed: _isDownloading
                          ? null
                          : () => _downloadAutoCheckReport(res),
                      icon: const Icon(Icons.download_rounded, size: 17),
                      label: const Text('Download Copy'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (kIsWeb &&
                    (res.reportHtml.isNotEmpty ||
                        res.inlineServerReportUrl.isNotEmpty ||
                        res.reportUrl.isNotEmpty))
                  buildWebAutoCheckEmbed(
                    vin: res.vin.isNotEmpty ? res.vin : res.queryUsed,
                    htmlContent: res.reportHtml,
                    inlineServerUrl: res.inlineServerReportUrl,
                    reportUrl: res.reportUrl,
                    height: 760,
                  )
                else if (!kIsWeb && _renderingAndroidPages)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 20),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        ),
                        const SizedBox(width: 10),
                        Flexible(
                          child: Text(
                            'Rendering full AutoCheck report pages...',
                            style: textTheme.bodySmall,
                          ),
                        ),
                      ],
                    ),
                  )
                else if (!kIsWeb && _androidRenderedPages.isNotEmpty)
                  Column(
                    children: [
                      for (var i = 0; i < _androidRenderedPages.length; i++)
                        Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            border: Border.all(color: scheme.outlineVariant),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: InteractiveViewer(
                              minScale: 1.0,
                              maxScale: 4.0,
                              child: Image.memory(
                                _androidRenderedPages[i],
                                fit: BoxFit.contain,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                if (res.historyEvents.isNotEmpty) ...[
                  if (kIsWeb || _androidRenderedPages.isNotEmpty)
                    const SizedBox(height: 14),
                  Text(
                    'Detailed Chronological History (${res.historyEvents.length} Recorded Events)',
                    style: textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 8),
                  ...res.historyEvents.take(25).map((ev) {
                    return Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerLowest,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: scheme.outlineVariant),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 10,
                            runSpacing: 4,
                            children: [
                              Text(
                                ev.eventDate,
                                style: textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                  color: scheme.primary,
                                ),
                              ),
                              if (ev.odometer.isNotEmpty)
                                Text(
                                  '${ev.odometer} mi',
                                  style: textTheme.labelMedium?.copyWith(
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              if (ev.location.isNotEmpty)
                                Text(
                                  ev.location,
                                  style: textTheme.bodySmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              if (ev.dataSource.isNotEmpty)
                                Text(
                                  '• ${ev.dataSource}',
                                  style: textTheme.bodySmall?.copyWith(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                            ],
                          ),
                          if (ev.details.isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text(
                              ev.details,
                              style: textTheme.bodySmall,
                            ),
                          ],
                        ],
                      ),
                    );
                  }),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildKpiTile({
    required ColorScheme scheme,
    required TextTheme textTheme,
    required IconData icon,
    required String label,
    required String value,
    required String subtitle,
    required bool positive,
  }) {
    return Container(
      width: 240,
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: positive
                    ? const Color(0xFF146C2E)
                    : const Color(0xFFB06000),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  label,
                  style: textTheme.labelMedium?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            value,
            style: textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            subtitle,
            style: textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
