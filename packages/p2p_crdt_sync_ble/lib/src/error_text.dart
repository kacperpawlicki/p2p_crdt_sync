import 'package:flutter/services.dart';

/// Android adds its whole stack trace to an error, which floods the log.
String describeError(Object error) =>
    error is PlatformException ? error.message ?? error.code : '$error';
