/// Reported when the changes of a document do not fit in one message, so
/// other devices do not get them.
final class DocumentTooLargeException implements Exception {
  final String documentId;

  const DocumentTooLargeException(this.documentId);

  @override
  String toString() =>
      'DocumentTooLargeException: the changes of document "$documentId" do '
      'not fit in one message';
}
