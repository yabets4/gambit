/// An HTTP-style error from the Gambit API: same status codes and `detail` text as the hub.
class ApiError implements Exception {
  ApiError(this.status, this.detail);
  final int status;
  final String detail;
  @override
  String toString() => detail;
}
