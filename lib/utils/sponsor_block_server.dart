abstract final class SponsorBlockServer {
  static String normalize(String value) =>
      value.trim().replaceFirst(RegExp(r'/+$'), '');

  static bool isValid(String value) {
    final uri = Uri.tryParse(value);
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty &&
        uri.userInfo.isEmpty &&
        !uri.hasQuery &&
        !uri.hasFragment;
  }

  static bool matches(String url, String server) {
    final base = normalize(server);
    return base.isNotEmpty && (url == base || url.startsWith('$base/'));
  }
}
