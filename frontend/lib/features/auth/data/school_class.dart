/// A class at school (`GET /classes`, and `school_class` on a student's profile).
class SchoolClass {
  const SchoolClass({required this.id, required this.name, required this.grade});

  final String id;

  /// e.g. "X-A".
  final String name;

  /// 10, 11 or 12.
  final int grade;

  factory SchoolClass.fromJson(Map<String, dynamic> json) => SchoolClass(
        id: json['class_id'] as String,
        name: json['name'] as String,
        grade: json['grade'] as int,
      );

  /// 10 -> "Kelas X".
  static String gradeLabel(int grade) =>
      'Kelas ${const {10: 'X', 11: 'XI', 12: 'XII'}[grade] ?? '$grade'}';
}
