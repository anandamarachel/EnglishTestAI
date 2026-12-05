import 'package:english_day_admin/data/tokens/token_store_memory.dart'
    if (dart.library.js_interop) 'package:english_day_admin/data/tokens/token_store_web.dart';

/// Access + refresh token of the signed-in admin.
typedef AdminTokens = ({String access, String refresh});

/// Where the session lives. On the web: the browser tab's sessionStorage, so a page
/// reload keeps the admin signed in but closing the tab signs out.
abstract class TokenStore {
  AdminTokens? read();
  void write(AdminTokens tokens);
  void clear();
}

/// The platform's store (sessionStorage on the web, memory elsewhere, e.g. tests).
TokenStore createTokenStore() => createPlatformTokenStore();

class MemoryTokenStore implements TokenStore {
  MemoryTokenStore([this._tokens]);
  AdminTokens? _tokens;

  @override
  AdminTokens? read() => _tokens;

  @override
  void write(AdminTokens tokens) => _tokens = tokens;

  @override
  void clear() => _tokens = null;
}
