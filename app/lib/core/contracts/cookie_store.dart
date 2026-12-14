/// The cookies the web views hold, for requests the app makes on their
/// behalf (a download behind a sign-in).
abstract interface class CookieStore {
  /// The value of a `Cookie` header for [url], or null when there are none.
  /// Only cookies that belong to that address are included.
  Future<String?> cookieHeaderFor(Uri url);
}
