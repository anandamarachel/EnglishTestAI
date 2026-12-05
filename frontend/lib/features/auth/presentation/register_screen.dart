import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:english_day/core/network/api_exception.dart' hide FieldError;
import 'package:english_day/core/theme/app_theme.dart';
import 'package:english_day/core/widgets/app_button.dart';
import 'package:english_day/core/widgets/app_text_field.dart';
import 'package:english_day/core/widgets/common.dart';
import 'package:english_day/features/auth/application/session_controller.dart';
import 'package:english_day/features/auth/data/auth_repository.dart';
import 'package:english_day/features/auth/data/school_class.dart';
import 'package:english_day/features/auth/data/user.dart';
import 'package:english_day/features/dashboard/presentation/dashboard_screen.dart';

// ---------------------------------------------------------------- Register
class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key, this.showErrors = false});

  /// Only the design gallery starts with errors shown.
  final bool showErrors;

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _name = TextEditingController();
  late final _email = TextEditingController(text: widget.showErrors ? 'rina.amelia@' : '');
  late final _password = TextEditingController(text: widget.showErrors ? '123456' : '');
  late final _confirm = TextEditingController(text: widget.showErrors ? '123456789' : '');
  String _role = 'Siswa';
  String? _classId;
  bool _loading = false;

  bool get _isStudent => roleByLabel[_role] == 'student';
  Map<String, String?> _errors = {};

  @override
  void initState() {
    super.initState();
    if (widget.showErrors) _errors = _validate();
  }

  @override
  void dispose() {
    for (final c in [_name, _email, _password, _confirm]) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, String?> _validate() {
    final emailOk = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(_email.text);
    final name = _name.text.trim();
    return {
      'name': name.isEmpty
          ? 'Nama lengkap wajib diisi.'
          : name.length > 100
              ? 'Nama maksimal 100 karakter.'
              : null,
      'email': emailOk ? null : 'Masukkan email yang valid.',
      'password': _password.text.length < 8
          ? 'Password minimal 8 karakter.'
          : _password.text.length > 256
              ? 'Password maksimal 256 karakter.'
              : null,
      'confirm': _confirm.text != _password.text || _confirm.text.isEmpty
          ? 'Konfirmasi password tidak sama.'
          : null,
      'class': _isStudent && _classId == null ? 'Pilih kelas kamu.' : null,
    };
  }

  /// Backend field names -> this form's fields, with the same Indonesian messages.
  static const _fieldByApi = {
    'display_name': 'name',
    'email': 'email',
    'password': 'password',
    'password_confirmation': 'confirm',
    'class_id': 'class',
  };
  static const _apiFieldMessage = {
    'name': 'Nama lengkap belum sesuai.',
    'email': 'Masukkan email yang valid.',
    'password': 'Password belum memenuhi syarat (8–256 karakter).',
    'confirm': 'Konfirmasi password tidak sama.',
    'class': 'Kelas ini tidak tersedia lagi. Pilih kelas lain.',
  };

  Future<void> _submit() async {
    FocusScope.of(context).unfocus();
    final errors = _validate();
    setState(() => _errors = errors);
    if (errors.values.any((e) => e != null)) return;
    setState(() => _loading = true);
    try {
      await ref.read(sessionControllerProvider.notifier).register(
            displayName: _name.text,
            email: _email.text,
            password: _password.text,
            passwordConfirmation: _confirm.text,
            role: roleByLabel[_role]!,
            classId: _isStudent ? _classId : null,
          );
      if (!mounted) return;
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const DashboardScreen()),
        (_) => false,
      );
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (e.code == 'EMAIL_ALREADY_REGISTERED') {
          _errors = {..._errors, 'email': 'Email ini sudah terdaftar. Silakan masuk.'};
        } else if (e.details.isNotEmpty) {
          if (e.details.any((d) => d.field == 'class_id')) {
            // The class was removed meanwhile: reload the list and ask again.
            _classId = null;
            ref.invalidate(classesProvider);
          }
          _errors = {
            ..._errors,
            for (final d in e.details)
              if (_fieldByApi[d.field] case final field?) field: _apiFieldMessage[field],
          };
        }
      });
      if (e.code != 'EMAIL_ALREADY_REGISTERED' && e.details.isEmpty) {
        showAppSnack(context, e.userMessage);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'Buat akun',
      bottom: AppButton(
        label: 'Daftar',
        loading: _loading,
        loadingLabel: 'Mendaftar…',
        onPressed: _submit,
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AppTextField(
              label: 'Nama lengkap',
              hint: 'Nama lengkap kamu',
              controller: _name,
              errorText: _errors['name'],
            ),
            const SizedBox(height: 16),
            AppTextField(
              label: 'Email',
              hint: 'nama@email.com',
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              errorText: _errors['email'],
            ),
            const SizedBox(height: 16),
            AppTextField(
              label: 'Password',
              hint: 'Masukkan password',
              controller: _password,
              obscure: true,
              errorText: _errors['password'],
            ),
            const SizedBox(height: 16),
            AppTextField(
              label: 'Konfirmasi password',
              hint: 'Ulangi password',
              controller: _confirm,
              obscure: true,
              errorText: _errors['confirm'],
            ),
            const SizedBox(height: 16),
            Text('Kamu sebagai', style: AppText.label),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final r in ['Siswa', 'Guru'])
                  AppChoiceChip(
                    label: r,
                    selected: _role == r,
                    onTap: () => setState(() => _role = r),
                  ),
              ],
            ),
            if (_isStudent) ...[
              const SizedBox(height: 20),
              _ClassPicker(
                selectedId: _classId,
                errorText: _errors['class'],
                onSelected: (id) => setState(() {
                  _classId = id;
                  _errors = {..._errors, 'class': null};
                }),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// The student's class, grouped by grade (Kelas X, XI, XII), from `GET /classes`.
class _ClassPicker extends ConsumerWidget {
  const _ClassPicker({required this.selectedId, required this.onSelected, this.errorText});

  final String? selectedId;
  final ValueChanged<String> onSelected;
  final String? errorText;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final classes = ref.watch(classesProvider);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Kelas', style: AppText.label),
        const SizedBox(height: 8),
        classes.when(
          loading: () => const SkeletonBlock(height: 48),
          error: (_, __) => Row(
            children: [
              Expanded(
                child: Text('Daftar kelas belum bisa dimuat.',
                    style: AppText.sans(size: 14, color: AppColors.textSecondary)),
              ),
              TextButton(
                onPressed: () => ref.invalidate(classesProvider),
                child: const Text('Coba lagi'),
              ),
            ],
          ),
          data: (items) {
            if (items.isEmpty) {
              return Text('Belum ada kelas. Minta guru atau admin sekolah menambahkannya.',
                  style: AppText.sans(size: 14, color: AppColors.textSecondary));
            }
            final grades = {for (final c in items) c.grade}.toList()..sort();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final grade in grades) ...[
                  Text(SchoolClass.gradeLabel(grade),
                      style: AppText.sans(size: 13, color: AppColors.textSecondary)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final c in items.where((c) => c.grade == grade))
                        AppChoiceChip(
                          label: c.name,
                          selected: c.id == selectedId,
                          onTap: () => onSelected(c.id),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                ],
              ],
            );
          },
        ),
        if (errorText != null) FieldError(errorText!),
      ],
    );
  }
}
