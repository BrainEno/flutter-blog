import 'package:belog/core/content_source/content_source_status.dart';
import 'package:belog/core/l10n/l10n.dart';
import 'package:belog/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

/// The one line on the Local library that says where this list comes from.
///
/// The screen already carries `localLibraryAccountNote` ("works offline, saved
/// on this device"), which is the *saving* half of the question. What was
/// missing is the half that only a build can answer: whether there is also a
/// remote content source here at all. Two builds of this app look identical and
/// differ in exactly that, so the row names the backend by its namespace when
/// one is compiled in, and says plainly that there is none otherwise.
class LocalLibrarySourceLine extends StatelessWidget {
  const LocalLibrarySourceLine({super.key, required this.status});

  final ContentSourceStatus status;

  @override
  Widget build(BuildContext context) {
    return Text(
      localLibrarySourceLine(context.l10n, status),
      key: const ValueKey('local-source-line'),
    );
  }
}

/// The copy itself, as a function, so both branches are testable without a
/// database - the same shape `localLibraryExportName` uses for the export
/// sheet, where the sentence is the whole product.
String localLibrarySourceLine(
  AppLocalizations l10n,
  ContentSourceStatus status,
) {
  final remote = status.remoteNamespace;
  return remote == null
      ? l10n.localLibrarySourceLineDeviceOnly
      : l10n.localLibrarySourceLineBackend(remote);
}
