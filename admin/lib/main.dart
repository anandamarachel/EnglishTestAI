import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_web_plugins/url_strategy.dart';

import 'package:english_day_admin/app.dart';
import 'package:english_day_admin/core/api_config.dart';
import 'package:english_day_admin/data/admin_repository.dart';
import 'package:english_day_admin/data/api_admin_repository.dart';
import 'package:english_day_admin/data/demo_admin_repository.dart';
import 'package:english_day_admin/data/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  usePathUrlStrategy(); // /students/s001 instead of /#/students/s001
  final AdminRepository repository = ApiConfig.demo
      ? DemoAdminRepository()
      : ApiAdminRepository(baseUrl: ApiConfig.baseUrl);
  // A reload keeps the admin signed in (same tab); otherwise the router shows /login.
  final admin = await repository.restore();
  runApp(ProviderScope(
    overrides: [
      adminRepositoryProvider.overrideWithValue(repository),
      initialAdminProvider.overrideWithValue(admin),
    ],
    child: const AdminApp(),
  ));
}
