import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/theme.dart';
import 'tv_remote.dart';

Future<String?> installedVersion() =>
    const MethodChannel('mv/app').invokeMethod<String>('version');

class ReleaseChanges {
  const ReleaseChanges(this.tag, this.text);
  final String tag;
  final String text;
}

class AppUpdate {
  const AppUpdate(
    this.tag,
    this.url, {
    this.changes = const [],
    this.historyIncomplete = false,
  });
  final String tag;
  final Uri url;
  final List<ReleaseChanges> changes;
  final bool historyIncomplete;
}

String releaseChangesText(dynamic body) {
  if (body is! String) return '';
  final marked = RegExp(
    r'<!-- muan:changes:start -->([\s\S]*?)<!-- muan:changes:end -->',
  ).firstMatch(body);
  // Older releases have no markers; only read their What's New section.
  final section =
      marked?.group(1) ??
      RegExp(
        r"^## What['’]s new[^\n]*\n([\s\S]*?)(?=^## |$(?![\s\S]))",
        multiLine: true,
        caseSensitive: false,
      ).firstMatch(body)?.group(1) ??
      '';
  return section
      .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '')
      .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m[1]!)
      .replaceAll(RegExp(r'<[^>]*>'), '')
      .replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '')
      .replaceAll('**', '')
      .replaceAll('`', '')
      .trim();
}

List<int>? _version(String value) {
  final match = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)$').firstMatch(value);
  return match == null
      ? null
      : [for (var i = 1; i <= 3; i++) int.parse(match[i]!)];
}

int _compareVersions(List<int> a, List<int> b) {
  for (var i = 0; i < 3; i++) {
    final comparison = a[i].compareTo(b[i]);
    if (comparison != 0) return comparison;
  }
  return 0;
}

List<ReleaseChanges> collectReleaseChanges(
  List<dynamic> releases,
  String installed,
  String latest,
) {
  final currentVersion = _version(installed)!;
  final latestVersion = _version(latest)!;
  final changes = <String, ReleaseChanges>{};
  for (final release in releases.whereType<Map<String, dynamic>>()) {
    final tag = release['tag_name'];
    if (tag is! String ||
        !tag.startsWith('v') ||
        release['draft'] == true ||
        release['prerelease'] == true) {
      continue;
    }
    final version = _version(tag);
    if (version == null ||
        _compareVersions(version, currentVersion) <= 0 ||
        _compareVersions(version, latestVersion) > 0) {
      continue;
    }
    changes.putIfAbsent(
      tag,
      () => ReleaseChanges(tag, releaseChangesText(release['body'])),
    );
  }
  return changes.values.toList()
    ..sort((a, b) => _compareVersions(_version(b.tag)!, _version(a.tag)!));
}

AppUpdate? parseUpdate(
  Map<String, dynamic> release,
  String installed, {
  bool isTv = false,
}) {
  final tag = release['tag_name'];
  final latest = tag is String
      ? RegExp(r'^v(\d+)\.(\d+)\.(\d+)$').firstMatch(tag)
      : null;
  final current = RegExp(r'^(\d+)\.(\d+)\.(\d+)$').firstMatch(installed);
  if (latest == null || current == null || release['assets'] is! List) {
    throw const FormatException('Invalid release or app version');
  }
  final asset = (release['assets'] as List)
      .whereType<Map<String, dynamic>>()
      .where((a) => a['name'] == 'Muan-${isTv ? 'TV-' : ''}$tag.apk')
      .firstOrNull;
  final url = Uri.tryParse(asset?['browser_download_url'] as String? ?? '');
  if (url == null || url.scheme != 'https' || url.host.isEmpty) {
    throw const FormatException('No valid APK release found');
  }
  for (var i = 1; i <= 3; i++) {
    final comparison = int.parse(latest[i]!).compareTo(int.parse(current[i]!));
    if (comparison != 0) {
      return comparison > 0
          ? AppUpdate(
              tag as String,
              url,
              changes: [
                ReleaseChanges(tag, releaseChangesText(release['body'])),
              ],
            )
          : null;
    }
  }
  return null;
}

Future<AppUpdate?> fetchUpdate(
  String installed, {
  HttpClient? client,
  bool isTv = false,
}) async {
  final http = client ?? HttpClient();
  Future<dynamic> requestJson(String path) async {
    final request = await http.getUrl(
      Uri.parse('https://api.github.com/repos/Gas-nontachai/muan/$path'),
    );
    request.headers.set('Accept', 'application/vnd.github+json');
    final response = await request.close();
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('Release request failed: ${response.statusCode}');
    }
    return jsonDecode(await response.transform(utf8.decoder).join());
  }

  try {
    final release = await requestJson(
      'releases/latest',
    ).timeout(const Duration(seconds: 10)) as Map<String, dynamic>;
    final update = parseUpdate(release, installed, isTv: isTv);
    if (update == null) return null;
    try {
      // Bound the optional history lookup; unavailable notes never block an APK.
      final history = await requestJson(
        'releases?per_page=100',
      ).timeout(const Duration(seconds: 3)) as List<dynamic>;
      return AppUpdate(
        update.tag,
        update.url,
        changes: collectReleaseChanges(
          [release, ...history],
          installed,
          update.tag,
        ),
        historyIncomplete: history.length >= 100,
      );
    } catch (_) {
      return AppUpdate(
        update.tag,
        update.url,
        changes: update.changes,
        historyIncomplete: true,
      );
    }
  } finally {
    http.close(force: true);
  }
}

AlertDialog _updateDialog({
  required String title,
  required Widget content,
  required List<Widget> actions,
}) => AlertDialog(
  scrollable: true,
  backgroundColor: Palette.appSurface,
  surfaceTintColor: Colors.transparent,
  insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
  titlePadding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
  contentPadding: const EdgeInsets.fromLTRB(20, 3, 20, 0),
  actionsPadding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
  actionsOverflowButtonSpacing: 4,
  titleTextStyle: const TextStyle(
    fontSize: 20,
    fontWeight: FontWeight.w600,
    color: Palette.appText,
    height: 1.25,
    fontFamily: Design.fontFamily,
  ),
  title: Text(title),
  content: SizedBox(width: 296, child: content),
  actions: actions,
);

const _versionStyle = TextStyle(
  fontSize: 12,
  color: Palette.appTextMuted,
  height: 1.4,
);

class UpdateAvailableDialog extends StatelessWidget {
  const UpdateAvailableDialog({
    super.key,
    required this.installed,
    required this.update,
  });
  final String installed;
  final AppUpdate update;

  Widget _notes(ReleaseChanges changes) {
    final text = changes.text.isEmpty
        ? 'No change details provided for this version.'
        : changes.text;
    final lines = text.split('\n');
    final heading = RegExp(
      r'^(Added|Changed|Deprecated|Removed|Fixed|Security)$',
      caseSensitive: false,
    );
    return Text.rich(
      TextSpan(
        children: [
          for (var i = 0; i < lines.length; i++)
            TextSpan(
              text:
                  '${i == 0 ? '' : '\n'}${lines[i].startsWith('- ') ? '• ${lines[i].substring(2)}' : lines[i]}',
              style: heading.hasMatch(lines[i].trim())
                  ? const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: Palette.appText,
                    )
                  : null,
            ),
        ],
      ),
      style: const TextStyle(
        fontSize: 12,
        height: 1.5,
        color: Palette.appTextMuted,
      ),
    );
  }

  @override
  Widget build(BuildContext context) => _updateDialog(
    title: 'Update available',
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          '${installed.startsWith('v') ? installed : 'v$installed'} → ${update.tag}',
          style: _versionStyle,
        ),
        const SizedBox(height: 15),
        ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: (MediaQuery.sizeOf(context).height * .3).clamp(
              0.0,
              170.0,
            ),
          ),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  "What's new",
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500),
                ),
                const SizedBox(height: 5),
                for (final changes in update.changes)
                  if (changes.tag == update.tag)
                    _notes(changes)
                  else
                    ExpansionTile(
                      tilePadding: EdgeInsets.zero,
                      title: Text(
                        changes.tag,
                        style: const TextStyle(fontSize: 12),
                      ),
                      children: [
                        Align(
                          alignment: Alignment.centerLeft,
                          child: _notes(changes),
                        ),
                      ],
                    ),
                if (update.changes.isEmpty)
                  _notes(const ReleaseChanges('', '')),
                if (update.historyIncomplete) ...[
                  const SizedBox(height: 12),
                  const Text(
                    'Some earlier releases may be missing. View release history for more details.',
                    style: _versionStyle,
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 9),
        TextButton(
          style: TextButton.styleFrom(
            padding: EdgeInsets.zero,
            minimumSize: const Size(0, 40),
            alignment: Alignment.centerLeft,
            foregroundColor: Palette.appTextMuted,
            textStyle: const TextStyle(
              fontSize: 11,
              decoration: TextDecoration.underline,
            ),
          ),
          onPressed: () async {
            try {
              final opened = await launchUrl(
                Uri.parse('https://github.com/Gas-nontachai/muan/releases'),
                mode: LaunchMode.externalApplication,
              );
              if (!opened) throw StateError('Could not open release history');
            } catch (_) {
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Could not open release history'),
                  ),
                );
              }
            }
          },
          child: const Text('View release history'),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Later'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        child: const Text('Download'),
      ),
    ],
  );
}

Future<void> checkForUpdates(BuildContext context, {bool manual = true}) async {
  try {
    final installed = await installedVersion();
    if (installed == null) {
      throw const FormatException('App version unavailable');
    }
    final update = await fetchUpdate(
      installed,
      isTv: TvRemoteLink.instance.isTv,
    );
    if (!context.mounted) return;
    if (update == null) {
      if (manual) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('You have the latest version')),
        );
      }
      return;
    }
    final download = await showDialog<bool>(
      context: context,
      builder: (context) =>
          UpdateAvailableDialog(installed: installed, update: update),
    );
    if (download == true && context.mounted) {
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => UpdateDownloadDialog(update: update),
      );
    }
  } catch (error) {
    if (manual && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not check for updates: $error')),
      );
    }
  }
}

Future<void> downloadUpdate(
  Uri url,
  File file, {
  required HttpClient client,
  required void Function(int received, int total) onProgress,
}) async {
  if (url.scheme != 'https' ||
      url.host != 'github.com' ||
      !url.path.startsWith('/Gas-nontachai/muan/releases/download/') ||
      !url.path.endsWith('.apk')) {
    throw const FormatException('Invalid update download URL');
  }
  IOSink? sink;
  try {
    final request = await client
        .getUrl(url)
        .timeout(const Duration(seconds: 30));
    final response = await request.close().timeout(const Duration(seconds: 30));
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('Download failed: ${response.statusCode}');
    }
    sink = file.openWrite();
    var received = 0;
    await for (final chunk in response.timeout(const Duration(seconds: 30))) {
      sink.add(chunk);
      // Keep writes bounded instead of buffering the entire APK in memory.
      await sink.flush();
      received += chunk.length;
      onProgress(received, response.contentLength);
    }
    await sink.close();
    sink = null;
    if (received == 0 ||
        (response.contentLength >= 0 && received != response.contentLength)) {
      throw const HttpException('Incomplete APK download');
    }
  } catch (_) {
    await sink?.close();
    if (await file.exists()) await file.delete();
    rethrow;
  }
}

class UpdateDownloadDialog extends StatefulWidget {
  const UpdateDownloadDialog({super.key, required this.update});
  final AppUpdate update;

  @override
  State<UpdateDownloadDialog> createState() => _UpdateDownloadDialogState();
}

class _UpdateDownloadDialogState extends State<UpdateDownloadDialog> {
  static const channel = MethodChannel('mv/app');
  HttpClient? _client;
  int _received = 0;
  int _total = -1;
  bool _ready = false;
  bool _busy = true;
  String? _error;
  String? _message;

  @override
  void initState() {
    super.initState();
    _download();
  }

  @override
  void dispose() {
    _client?.close(force: true);
    super.dispose();
  }

  Future<void> _download() async {
    setState(() {
      _busy = true;
      _error = null;
      _received = 0;
      _total = -1;
    });
    final client = HttpClient();
    _client = client;
    try {
      final path = await channel.invokeMethod<String>('updatePath');
      if (path == null) {
        throw const FileSystemException('Update storage unavailable');
      }
      if (!mounted) return;
      await downloadUpdate(
        widget.update.url,
        File(path),
        client: client,
        onProgress: (received, total) {
          if (mounted) {
            setState(() {
              _received = received;
              _total = total;
            });
          }
        },
      );
      if (!mounted) return;
      setState(() {
        _ready = true;
        _busy = false;
      });
      await _install();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = 'Download failed: $error';
          _busy = false;
        });
      }
    } finally {
      client.close(force: true);
    }
  }

  Future<void> _install() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final opened = await channel.invokeMethod<bool>('installUpdate');
      if (!mounted) return;
      setState(() {
        _message = opened == true
            ? 'Confirm installation in Android. You can reopen the installer below.'
            : 'Allow installs from this app, then return and select Install.';
      });
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = 'Could not open installer: $error';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final progress = _total > 0 ? (_received / _total).clamp(0.0, 1.0) : null;
    return PopScope(
      canPop: !_busy,
      child: _updateDialog(
        title: _ready ? 'Ready to install' : 'Downloading update',
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.update.tag, style: _versionStyle),
            if (!_ready) ...[
              const SizedBox(height: 14),
              LinearProgressIndicator(
                value: _error == null ? progress : 0,
                semanticsLabel: 'Update download',
                minHeight: 4,
                borderRadius: BorderRadius.circular(99),
                backgroundColor: Palette.appSurfaceActive,
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '${(_received / 1048576).toStringAsFixed(1)} MB${progress == null ? '' : ' / ${(_total / 1048576).toStringAsFixed(1)} MB'}',
                      style: _versionStyle,
                    ),
                  ),
                  if (progress != null)
                    Text(
                      '${(progress * 100).floor()}%',
                      style: _versionStyle.copyWith(color: Palette.appText),
                    ),
                ],
              ),
            ],
            if (_message != null) Text(_message!),
            if (_error != null) Text(_error!),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () {
              _client?.close(force: true);
              Navigator.pop(context);
            },
            child: Text(_ready ? 'Close' : 'Cancel'),
          ),
          if (!_busy && (_ready || _error != null))
            FilledButton(
              onPressed: _ready ? _install : _download,
              child: Text(_ready ? 'Install' : 'Retry'),
            ),
        ],
      ),
    );
  }
}
