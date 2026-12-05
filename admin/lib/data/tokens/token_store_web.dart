import 'package:web/web.dart' as web;

import 'package:english_day_admin/data/tokens/token_store.dart';

TokenStore createPlatformTokenStore() => _SessionStorageTokenStore();

/// Per browser tab: survives reloads, gone when the tab closes. Never localStorage,
/// so a shared school computer does not keep an admin signed in.
class _SessionStorageTokenStore implements TokenStore {
  static const _access = 'english_day_admin.access';
  static const _refresh = 'english_day_admin.refresh';

  @override
  AdminTokens? read() {
    final access = web.window.sessionStorage.getItem(_access);
    final refresh = web.window.sessionStorage.getItem(_refresh);
    return access == null || refresh == null ? null : (access: access, refresh: refresh);
  }

  @override
  void write(AdminTokens tokens) {
    web.window.sessionStorage.setItem(_access, tokens.access);
    web.window.sessionStorage.setItem(_refresh, tokens.refresh);
  }

  @override
  void clear() {
    web.window.sessionStorage.removeItem(_access);
    web.window.sessionStorage.removeItem(_refresh);
  }
}
