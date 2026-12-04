import 'dart:convert';

import 'package:crypto/crypto.dart';

/// The hash of one audit log entry. Each entry includes the hash of the one
/// before it, so changing or removing an old entry breaks every hash after.
String auditHash({
  required int sequence,
  required String event,
  required String actor,
  required String? proposalId,
  required Map<String, Object?>? diff,
  required String prevHash,
  required DateTime at,
}) => sha256
    .convert(
      utf8.encode(
        jsonEncode([
          sequence,
          event,
          actor,
          proposalId,
          diff,
          prevHash,
          at.toUtc().toIso8601String(),
        ]),
      ),
    )
    .toString();
