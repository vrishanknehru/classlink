import 'dart:io';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../api/api_client.dart';
import '../api/assignment_models.dart';
import '../util/upload_file.dart';
import 'widgets.dart';

/// What to tell the user about an error from a file or API action.
String actionError(Object error) => switch (error) {
  ApiException e => e.message,
  UploadRefused e => friendlyMessage(e.code),
  _ => 'That did not work: $error',
};

/// Save downloaded bytes to a temporary file and open the share sheet, from
/// which the user can open or keep it.
Future<void> shareDownload(Uint8List bytes, String filename) async {
  final dir = await (await getTemporaryDirectory()).createTemp('classlink');
  final name = filename.split(RegExp(r'[/\\]')).last;
  final file = File('${dir.path}/$name');
  await file.writeAsBytes(bytes, flush: true);
  await Share.shareXFiles([XFile(file.path)]);
}

/// A file the user can tap to download.
class DownloadTile extends StatefulWidget {
  final String label;
  final FileInfo file;
  final Future<Uint8List> Function() fetch;

  const DownloadTile({
    super.key,
    required this.label,
    required this.file,
    required this.fetch,
  });

  @override
  State<DownloadTile> createState() => _DownloadTileState();
}

class _DownloadTileState extends State<DownloadTile> {
  bool _busy = false;

  Future<void> _download() async {
    setState(() => _busy = true);
    try {
      await shareDownload(await widget.fetch(), widget.file.filename);
    } catch (e) {
      if (mounted) showSnack(context, actionError(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.attach_file),
    title: Text(widget.file.filename),
    subtitle: Text('${widget.label} · ${widget.file.sizeLabel}'),
    trailing: _busy
        ? const SizedBox.square(
            dimension: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          )
        : const Icon(Icons.file_download_outlined),
    onTap: _busy ? null : _download,
  );
}

/// Loads a list, with loading, error, retry, empty and pull to refresh states.
class LoadedList<T> extends StatelessWidget {
  final Future<List<T>> future;
  final Future<void> Function() onReload;
  final IconData emptyIcon;
  final String emptyMessage;
  final List<Widget> header;
  final Widget Function(BuildContext, T) item;

  const LoadedList({
    super.key,
    required this.future,
    required this.onReload,
    required this.emptyIcon,
    required this.emptyMessage,
    required this.item,
    this.header = const [],
  });

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: onReload,
    child: FutureBuilder<List<T>>(
      future: future,
      builder: (context, snap) {
        if (snap.connectionState != ConnectionState.done) {
          return const CenteredMessage(message: 'Loading…', loading: true);
        }
        final rows = snap.data;
        return ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            ...header,
            if (snap.hasError)
              CenteredMessage(
                icon: Icons.cloud_off,
                message: actionError(snap.error!),
                actions: [
                  FilledButton(onPressed: onReload, child: const Text('Retry')),
                ],
              )
            else if (rows!.isEmpty)
              CenteredMessage(icon: emptyIcon, message: emptyMessage)
            else
              for (final row in rows) item(context, row),
          ],
        );
      },
    ),
  );
}
