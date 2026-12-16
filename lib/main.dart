import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:crypto/crypto.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite_mobile;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:url_launcher/url_launcher.dart';

const String _dbFileName = 'iran_residence_tracker_clean.db';

// Developer info
const String developerNameAr = 'عبدالله احمد حسن';
const String developerNameEn = 'Abdullah Ahmed Hassan';
const String instagramHandle = '@aarmcr7';
const String instagramUrl = 'https://www.instagram.com/aarmcr7/';
const String githubHandle = '@farmcr7';
const String githubUrl = 'https://github.com/farmcr7';

/// Instagram logo drawn in code (no image or extra package needed).
class InstagramLogo extends StatelessWidget {
  final double size;
  const InstagramLogo({super.key, this.size = 20});

  @override
  Widget build(BuildContext context) =>
      CustomPaint(size: Size(size, size), painter: _InstagramLogoPainter());
}

class _InstagramLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final shader = const LinearGradient(
      begin: Alignment.bottomLeft,
      end: Alignment.topRight,
      colors: [
        Color(0xFFFEDA75),
        Color(0xFFFA7E1E),
        Color(0xFFD62976),
        Color(0xFF962FBF),
        Color(0xFF4F5BD5),
      ],
    ).createShader(rect);
    final stroke = size.width * 0.09;
    final line = Paint()
      ..shader = shader
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect.deflate(stroke / 2), Radius.circular(size.width * 0.28)),
      line,
    );
    canvas.drawCircle(rect.center, size.width * 0.22, line);
    canvas.drawCircle(
      Offset(size.width * 0.76, size.width * 0.24),
      size.width * 0.055,
      Paint()..shader = shader,
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

// ---------------------------------------------------------------------------
// Auto-update (GitHub Releases)
// ---------------------------------------------------------------------------

/// Must match the release tag you publish (tag v1.0.1 -> '1.0.1').
const String appVersion = '1.0.7';
const String updateRepo = 'farmcr7/residence-tracker';

class UpdateInfo {
  final String version;
  final String notes;
  final String? windowsUrl;
  final String? windowsDigest;
  final String? androidUrl;
  final String? androidDigest;
  const UpdateInfo({
    required this.version,
    required this.notes,
    this.windowsUrl,
    this.windowsDigest,
    this.androidUrl,
    this.androidDigest,
  });
}

class UpdateCheck {
  final UpdateInfo? info;
  final bool failed;
  const UpdateCheck({this.info, this.failed = false});
}

List<int> _parseVersion(String v) => v
    .replaceFirst(RegExp(r'^[vV]'), '')
    .split(RegExp(r'[.+-]'))
    .map((part) => int.tryParse(part) ?? 0)
    .toList();

bool _isNewerVersion(String remote, String local) {
  final a = _parseVersion(remote);
  final b = _parseVersion(local);
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0;
    final y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

Future<UpdateCheck> checkForUpdate() async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final req = await client.getUrl(Uri.parse('https://api.github.com/repos/$updateRepo/releases/latest'));
    req.headers.set('Accept', 'application/vnd.github+json');
    req.headers.set('User-Agent', 'residence-tracker');
    final res = await req.close().timeout(const Duration(seconds: 15));
    if (res.statusCode != 200) return const UpdateCheck(failed: true);
    final json = jsonDecode(await res.transform(utf8.decoder).join()) as Map<String, dynamic>;
    final tag = (json['tag_name'] as String?) ?? '';
    if (tag.isEmpty) return const UpdateCheck(failed: true);
    if (!_isNewerVersion(tag, appVersion)) return const UpdateCheck();
    String? winUrl, winDigest, apkUrl, apkDigest;
    for (final asset in (json['assets'] as List? ?? const [])) {
      final name = ((asset as Map)['name'] as String? ?? '').toLowerCase();
      final url = asset['browser_download_url'] as String?;
      if (name.endsWith('.exe') && winUrl == null) {
        winUrl = url;
        winDigest = asset['digest'] as String?;
      } else if (name.endsWith('.apk') && apkUrl == null) {
        apkUrl = url;
        apkDigest = asset['digest'] as String?;
      }
    }
    return UpdateCheck(
      info: UpdateInfo(
        version: tag.replaceFirst(RegExp(r'^[vV]'), ''),
        notes: (json['body'] as String? ?? '').trim(),
        windowsUrl: winUrl,
        windowsDigest: winDigest,
        androidUrl: apkUrl,
        androidDigest: apkDigest,
      ),
    );
  } catch (_) {
    return const UpdateCheck(failed: true);
  } finally {
    client.close(force: true);
  }
}

bool _updateCheckedThisSession = false;

Future<void> runUpdateFlow(BuildContext context, {required bool manual}) async {
  void say(String text) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  if (!(Platform.isWindows || Platform.isAndroid)) {
    if (manual) say(tr('Could not check for updates.'));
    return;
  }
  if (manual) say(tr('Checking for updates...'));
  final check = await checkForUpdate();
  if (!context.mounted) return;
  if (check.failed) {
    if (manual) say(tr('Could not check for updates.'));
    return;
  }
  final info = check.info;
  if (info == null) {
    if (manual) say(tr('You have the latest version.'));
    return;
  }
  final available = Platform.isWindows ? info.windowsUrl != null : info.androidUrl != null;
  if (!available) {
    if (manual) say(tr('Could not check for updates.'));
    return;
  }
  final notes = info.notes.length > 400 ? '${info.notes.substring(0, 400)}...' : info.notes;
  final accepted = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(tr('Update available')),
      content: SingleChildScrollView(
        child: Text('${tr('New version')}: ${info.version}\n${tr('Current version')}: $appVersion${notes.isEmpty ? '' : '\n\n$notes'}'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Later'))),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(tr('Update now')),
        ),
      ],
    ),
  );
  if (accepted != true || !context.mounted) return;
  if (Platform.isAndroid) {
    await _installAndroidUpdate(context, info);
    return;
  }
  await _installWindowsUpdate(context, info);
}

const MethodChannel _installerChannel = MethodChannel('residence_tracker/installer');

void _showProgressDialog(BuildContext context, ValueNotifier<double?> progress) {
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (_) => AlertDialog(
      title: Text(tr('Downloading update...')),
      content: ValueListenableBuilder<double?>(
        valueListenable: progress,
        builder: (_, value, _) => Column(mainAxisSize: MainAxisSize.min, children: [
          LinearProgressIndicator(value: value),
          const SizedBox(height: 12),
          Text(value == null ? '' : '${(value * 100).round()}%'),
        ]),
      ),
    ),
  );
}

/// Downloads [url] into [dir] and checks it against the SHA-256 that GitHub
/// publishes for the release asset. Throws on any failure.
Future<File> _downloadVerified(
  String url,
  String fileName,
  String? digest,
  Directory dir,
  ValueNotifier<double?> progress,
) async {
  if (digest == null || !RegExp(r'^sha256:[0-9a-fA-F]{64}$').hasMatch(digest)) {
    throw const FormatException('missing or invalid SHA-256 digest');
  }
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
  try {
    final req = await client.getUrl(Uri.parse(url));
    req.headers.set('User-Agent', 'residence-tracker');
    final res = await req.close();
    if (res.statusCode != 200) throw HttpException('HTTP ${res.statusCode}');
    final file = File(p.join(dir.path, fileName));
    final sink = file.openWrite();
    var received = 0;
    final total = res.contentLength;
    await for (final chunk in res) {
      sink.add(chunk);
      received += chunk.length;
      if (total > 0) progress.value = received / total;
    }
    await sink.close();
    final actual = (await sha256.bind(file.openRead()).first).toString();
    if (actual != digest.substring(7).toLowerCase()) {
      await file.delete();
      throw const FormatException('checksum mismatch');
    }
    return file;
  } finally {
    client.close(force: true);
  }
}

Future<void> _installWindowsUpdate(BuildContext context, UpdateInfo info) async {
  final progress = ValueNotifier<double?>(null);
  var dialogOpen = true;
  void closeDialog() {
    if (dialogOpen && context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    dialogOpen = false;
  }

  _showProgressDialog(context, progress);
  try {
    final file = await _downloadVerified(
      info.windowsUrl!,
      'ResidenceTrackerSetup_${info.version}.exe',
      info.windowsDigest,
      Directory.systemTemp,
      progress,
    );
    closeDialog();
    // /VERYSILENT: no installer window at all. The installer relaunches the app when done.
    await Process.start(
      file.path,
      ['/VERYSILENT', '/SUPPRESSMSGBOXES', '/NORESTART', '/CLOSEAPPLICATIONS', '/RESTARTAPPLICATIONS'],
      mode: ProcessStartMode.detached,
    );
    // Exit so the installer can replace the program files.
    exit(0);
  } catch (_) {
    closeDialog();
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Update failed. Please try again later.'))));
    }
  }
}

Future<void> _installAndroidUpdate(BuildContext context, UpdateInfo info) async {
  void say(String text) {
    if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  // One-time permission: "install unknown apps" for this app.
  try {
    final allowed = await _installerChannel.invokeMethod<bool>('canInstall') ?? false;
    if (!context.mounted) return;
    if (!allowed) {
      final openSettings = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('Permission needed')),
          content: Text(tr('To update inside the app, allow installing apps from this app, then come back and press Update again.')),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Open settings'))),
          ],
        ),
      );
      if (openSettings == true) await _installerChannel.invokeMethod('openInstallSettings');
      return;
    }
  } catch (_) {
    say(tr('Update failed. Please try again later.'));
    return;
  }

  final progress = ValueNotifier<double?>(null);
  var dialogOpen = true;
  void closeDialog() {
    if (dialogOpen && context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
    dialogOpen = false;
  }

  _showProgressDialog(context, progress);
  try {
    final dir = await getTemporaryDirectory();
    // Remove leftovers from earlier updates.
    for (final entity in dir.listSync()) {
      if (entity is File && p.basename(entity.path).startsWith('ResidenceTrackerUpdate_')) {
        try {
          entity.deleteSync();
        } catch (_) {}
      }
    }
    final file = await _downloadVerified(
      info.androidUrl!,
      'ResidenceTrackerUpdate_${info.version}.apk',
      info.androidDigest,
      dir,
      progress,
    );
    closeDialog();
    // Opens Android's own install screen (one confirmation tap).
    await _installerChannel.invokeMethod('installApk', {'path': file.path});
  } catch (_) {
    closeDialog();
    say(tr('Update failed. Please try again later.'));
  }
}

Future<void> openInstagram(BuildContext context) async {
  var opened = false;
  try {
    opened = await launchUrl(Uri.parse(instagramUrl), mode: LaunchMode.externalApplication);
  } catch (_) {}
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Could not open the link.'))));
  }
}

Future<void> openGitHub(BuildContext context) async {
  var opened = false;
  try {
    opened = await launchUrl(
      Uri.parse(githubUrl),
      mode: LaunchMode.externalApplication,
    );
  } catch (_) {}
  if (!opened && context.mounted) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(tr('Could not open the link.'))));
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  } else {
    // Android / iOS use the native sqflite plugin.
    databaseFactory = sqflite_mobile.databaseFactory;
  }
  await AppDatabase.instance.database;
  final savedTheme = await AppDatabase.instance.getSetting('theme_mode');
  runApp(ResidenceTrackerApp(
    initialThemeMode: savedTheme == 'dark' ? ThemeMode.dark : ThemeMode.light,
  ));
}

String appLanguage = 'ar';

String tr(String key) {
  if (appLanguage == 'en') return key;
  const ar = <String, String>{
    'Iran Residence Tracker': 'متتبع الإقامة في إيران',
    'Welcome to Iran Residence Tracker': 'أهلاً بك في متتبع الإقامة في إيران',
    'Welcome': 'أهلاً بك',
    'Trip': 'رحلة رقم',
    'Check for updates': 'التحقق من التحديثات',
    'Checking for updates...': 'جارٍ التحقق من التحديثات...',
    'You have the latest version.': 'عندك آخر نسخة.',
    'Could not check for updates.': 'تعذّر التحقق من التحديثات.',
    'Update available': 'يوجد تحديث جديد',
    'New version': 'النسخة الجديدة',
    'Current version': 'النسخة الحالية',
    'Version': 'النسخة',
    'Later': 'لاحقاً',
    'Update now': 'تحديث الآن',
    'Download update': 'تنزيل التحديث',
    'Downloading update...': 'جارٍ تنزيل التحديث...',
    'Update failed. Please try again later.': 'فشل التحديث. حاول مرة أخرى لاحقاً.',
    'Permission needed': 'مطلوب إذن',
    'To update inside the app, allow installing apps from this app, then come back and press Update again.': 'حتى يتحدث البرنامج من داخله، اسمح بتثبيت التطبيقات من هذا البرنامج، ثم ارجع واضغط تحديث مرة ثانية.',
    'Open settings': 'فتح الإعدادات',
    'Entry date to Iran': 'تاريخ الدخول إلى إيران',
    'Exit date from Iran': 'تاريخ الخروج من إيران',
    'Days in Iran': 'مدة البقاء في إيران',
    'day(s)': 'يوم',
    'Developer': 'المطور',
    'Instagram': 'انستغرام',
    'Could not open the link.': 'تعذّر فتح الرابط.',
    'Create your student profile to start tracking your residence days and travel history.':
        'أنشئ ملفك الدراسي حتى تبدأ بمتابعة أيام الإقامة وسجل السفر.',
    'Create student profile': 'إنشاء ملف طالب',
    'Arabic': 'العربية',
    'English': 'English',
    'Change language': 'تغيير اللغة',
    'Dashboard': 'الرئيسية',
    'Travel history': 'سجل السفر',
    'History': 'السجل',
    'Settings': 'الإعدادات',
    'Add student': 'إضافة طالب',
    'Switch student': 'تبديل الطالب',
    'Edit current student': 'تعديل ملف الطالب',
    'Delete current student': 'حذف ملف الطالب',
    'Welcome, ': 'أهلاً، ',
    'Continuous residence plan': 'نظام الإقامة المتصلة',
    'Accumulated residence plan': 'نظام الإقامة المنفصلة',
    'Add trip': 'إضافة رحلة',
    'Residence permit status': 'حالة الإقامة الرسمية',
    'Permit is active': 'الإقامة الرسمية مفعّلة',
    'Permit is inactive': 'الإقامة الرسمية غير مفعّلة',
    'Tap to activate or deactivate the permit.': 'اضغط لتفعيل أو إيقاف الإقامة الرسمية.',
    'Residence progress': 'تقدم الإقامة',
    'Starting out': 'بداية المشوار',
    'Keep going': 'كمل، تكدر!',
    'Halfway there': 'وصلت نص الطريق',
    'Great progress': 'تقدمك حلو!',
    'Almost there': 'قربت توصل!',
    'Residence completed!': 'كملت مدة الإقامة! 🎉',
    'Residence days': 'أيام الإقامة',
    'Absence days': 'أيام الأجازة المستخدمة',
    'Required period': 'الأقامة المطلوبة',
    'Leave allowance': 'أيام الاجازة',
    'days completed out of': 'يوم مكتمل من',
    'required days': 'يوم مطلوب',
    'days remaining': 'يوم متبقٍ',
    'Estimated completion': 'موعد الإنجاز المتوقع',
    'Not available yet': 'غير متاح حالياً',
    'Based on the required residence period and recorded absences.':
        'حسب مدة الإقامة المطلوبة والغيابات المسجلة.',
    'Add travel records to calculate absence days.':
        'أضف سجلات السفر لحساب أيام الغياب.',
    'Residence permit': 'الإقامة الرسمية',
    'Active': 'مفعّلة',
    'The 30-day entry counter and overstay estimate are disabled.':
        'تم إيقاف عداد الثلاثين يوماً وتقدير غرامة التجاوز.',
    'Entry stay counter': 'عداد مدة البقاء بعد الدخول',
    'No active stay': 'لا توجد إقامة دخول مفتوحة',
    'Last permitted day:': 'آخر يوم مسموح:',
    'Add an open travel record to start counting.':
        'أضف رحلة دخول بدون تاريخ خروج لبدء العد.',
    'Estimated overstay fine': 'الغرامة التقديرية للتجاوز',
    'toman': 'تومان',
    'overstay days': 'أيام تجاوز',
    'per day': 'لكل يوم',
    'Recent travel': 'أحدث الرحلات',
    'No travel records yet. Add your first entry.':
        'لا توجد سجلات سفر بعد. أضف أول دخول.',
    'Travel record': 'سجل سفر',
    'Entry': 'الدخول',
    'Exit': 'الخروج',
    'Edit': 'تعديل',
    'Delete': 'حذف',
    'Cancel': 'إلغاء',
    'Save': 'حفظ',
    'Name': 'الاسم',
    'Residence start date': 'تاريخ بدء الإقامة',
    'Required months': 'الأقامة المطلوبة (بالأشهر)',
    'Leave allowance (days)': 'أيام الاجازة',
    'Residence mode': 'نظام الإقامة',
    'Continuous': 'متصلة',
    'Accumulated': 'منفصلة',
    'Study end date (optional)': 'تاريخ انتهاء الدراسة (اختياري)',
    '30-day stay limit': 'حد البقاء لكل دخول (أيام)',
    'Daily fine estimate (toman)': 'الغرامة اليومية التقديرية (تومان)',
    'Student profile': 'ملف الطالب',
    'Please enter a name.': 'يرجى إدخال الاسم.',
    'Invalid number.': 'الرقم غير صحيح.',
    'Select date': 'اختيار التاريخ',
    'Entry date': 'تاريخ الدخول',
    'Entry time (optional)': 'وقت الدخول (اختياري)',
    'Exit date (optional)': 'تاريخ الخروج (اختياري)',
    'Exit time (optional)': 'وقت الخروج (اختياري)',
    'Passport page number (optional)': 'رقم صفحة الجواز (اختياري)',
    'Note (optional)': 'ملاحظة (اختياري)',
    'A travel record with no exit date represents your current stay.':
        'سجل السفر الذي لا يحتوي على تاريخ خروج يمثل إقامتك الحالية.',
    'Delete student profile?': 'حذف ملف الطالب؟',
    'This permanently deletes this student and all of this student’s travel records.':
        'سيؤدي هذا إلى حذف ملف الطالب وجميع سجلات سفره نهائياً.',
    'Delete travel record?': 'حذف سجل السفر؟',
    'This travel record will be permanently deleted.':
        'سيتم حذف سجل السفر نهائياً.',
    'No student selected': 'لم يتم اختيار طالب',
    'Student saved': 'تم حفظ ملف الطالب',
    'Travel record saved': 'تم حفظ سجل السفر',
    'Language': 'اللغة',
    'Student settings': 'إعدادات الطالب',
    'Add your first entry': 'أضف أول دخول',
    'No records yet': 'لا توجد سجلات بعد',
    'Edit student': 'تعديل بيانات الطالب',
    'Edit travel record': 'تعديل سجل السفر',
    'Please enter valid values.': 'يرجى إدخال قيم صحيحة.',
    'A current stay is already open. Close it before adding another entry.':
        'توجد إقامة دخول مفتوحة بالفعل. أغلقها قبل إضافة دخول آخر.',
    'Current stay': 'الإقامة الحالية',
    'Still inside Iran': 'ما زلت داخل إيران',
    'Exit date': 'تاريخ الخروج',
    'Open stay: no exit date or exit page will be recorded.':
        'إقامة مفتوحة: لن يُسجَّل تاريخ خروج ولا رقم صفحة خروج.',
    'Entry passport page (optional)': 'رقم صفحة الدخول (اختياري)',
    'Exit passport page (optional)': 'رقم صفحة الخروج (اختياري)',
    'Entry page': 'صفحة الدخول',
    'Exit page': 'صفحة الخروج',
    'Ongoing': 'مستمرة',
    'Note': 'ملاحظة',
    'Entry time': 'وقت الدخول',
    'Exit time': 'وقت الخروج',
    'Please choose an exit date.': 'يرجى اختيار تاريخ الخروج.',
    'Dark mode': 'الوضع الليلي',
    'Light mode': 'الوضع النهاري',
  };
  return ar[key] ?? key;
}

String dateText(DateTime? date) {
  if (date == null) return '—';
  return DateFormat('yyyy-MM-dd').format(date);
}

DateTime dateOnly(DateTime value) =>
    DateTime(value.year, value.month, value.day);

class Student {
  final int? id;
  final String name;
  final DateTime startDate;
  final int requiredMonths;
  final int leaveAllowance;
  final String residenceMode;
  final DateTime? studyEndDate;
  final bool hasPermit;
  final int stayLimitDays;
  final int dailyFineToman;

  const Student({
    this.id,
    required this.name,
    required this.startDate,
    required this.requiredMonths,
    required this.leaveAllowance,
    required this.residenceMode,
    this.studyEndDate,
    required this.hasPermit,
    required this.stayLimitDays,
    required this.dailyFineToman,
  });

  int get requiredDays => requiredMonths * 30;

  Map<String, Object?> toMap() => {
        'id': id,
        'name': name,
        'start_date': startDate.toIso8601String(),
        'required_months': requiredMonths,
        'leave_allowance': leaveAllowance,
        'residence_mode': residenceMode,
        'study_end_date': studyEndDate?.toIso8601String(),
        'has_permit': hasPermit ? 1 : 0,
        'stay_limit_days': stayLimitDays,
        'daily_fine_toman': dailyFineToman,
      };

  factory Student.fromMap(Map<String, Object?> map) => Student(
        id: map['id'] as int?,
        name: map['name'] as String,
        startDate: DateTime.parse(map['start_date'] as String),
        requiredMonths: map['required_months'] as int,
        leaveAllowance: map['leave_allowance'] as int,
        residenceMode: map['residence_mode'] as String,
        studyEndDate: map['study_end_date'] == null
            ? null
            : DateTime.parse(map['study_end_date'] as String),
        hasPermit: (map['has_permit'] as int) == 1,
        stayLimitDays: map['stay_limit_days'] as int,
        dailyFineToman: map['daily_fine_toman'] as int,
      );
}

class TravelRecord {
  final int? id;
  final int studentId;
  final DateTime entryDate;
  final String entryTime;
  final DateTime? exitDate;
  final String exitTime;
  final String passportPage; // entry passport page
  final String exitPassportPage;
  final String note;

  const TravelRecord({
    this.id,
    required this.studentId,
    required this.entryDate,
    required this.entryTime,
    required this.exitDate,
    required this.exitTime,
    required this.passportPage,
    this.exitPassportPage = '',
    required this.note,
  });

  Map<String, Object?> toMap() => {
        'id': id,
        'student_id': studentId,
        'entry_date': entryDate.toIso8601String(),
        'entry_time': entryTime,
        'exit_date': exitDate?.toIso8601String(),
        'exit_time': exitTime,
        'passport_page': passportPage,
        'exit_passport_page': exitPassportPage,
        'note': note,
      };

  factory TravelRecord.fromMap(Map<String, Object?> map) => TravelRecord(
        id: map['id'] as int?,
        studentId: map['student_id'] as int,
        entryDate: DateTime.parse(map['entry_date'] as String),
        entryTime: map['entry_time'] as String? ?? '',
        exitDate: map['exit_date'] == null
            ? null
            : DateTime.parse(map['exit_date'] as String),
        exitTime: map['exit_time'] as String? ?? '',
        passportPage: map['passport_page'] as String? ?? '',
        exitPassportPage: map['exit_passport_page'] as String? ?? '',
        note: map['note'] as String? ?? '',
      );
}

class AppDatabase {
  AppDatabase._();
  static final AppDatabase instance = AppDatabase._();
  Database? _db;

  Future<Database> get database async {
    if (_db != null) return _db!;
    final dir = await getApplicationSupportDirectory();
    await dir.create(recursive: true);
    final path = p.join(dir.path, _dbFileName);

    // One-time safety copy of the existing database before the v2 upgrade.
    try {
      final existing = File(path);
      final backup = File('$path.before_v2.bak');
      if (await existing.exists() && !await backup.exists()) {
        await existing.copy(backup.path);
      }
    } catch (_) {}

    _db = await openDatabase(
      path,
      version: 2,
      onUpgrade: (db, oldVersion, newVersion) async {
        // Additive only: no existing table or row is dropped or rewritten.
        if (oldVersion < 2) {
          await db.execute(
              "ALTER TABLE travel_records ADD COLUMN exit_passport_page TEXT NOT NULL DEFAULT ''");
          await db.execute(
              'CREATE TABLE IF NOT EXISTS app_settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)');
        }
      },
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE students(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            start_date TEXT NOT NULL,
            required_months INTEGER NOT NULL,
            leave_allowance INTEGER NOT NULL,
            residence_mode TEXT NOT NULL,
            study_end_date TEXT,
            has_permit INTEGER NOT NULL DEFAULT 0,
            stay_limit_days INTEGER NOT NULL DEFAULT 30,
            daily_fine_toman INTEGER NOT NULL DEFAULT 500
          )
        ''');
        await db.execute('''
          CREATE TABLE travel_records(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            student_id INTEGER NOT NULL,
            entry_date TEXT NOT NULL,
            entry_time TEXT NOT NULL DEFAULT '',
            exit_date TEXT,
            exit_time TEXT NOT NULL DEFAULT '',
            passport_page TEXT NOT NULL DEFAULT '',
            exit_passport_page TEXT NOT NULL DEFAULT '',
            note TEXT NOT NULL DEFAULT '',
            FOREIGN KEY(student_id) REFERENCES students(id) ON DELETE CASCADE
          )
        ''');
        await db.execute(
            'CREATE TABLE IF NOT EXISTS app_settings(key TEXT PRIMARY KEY, value TEXT NOT NULL)');
      },
    );
    return _db!;
  }

  Future<String?> getSetting(String key) async {
    final db = await database;
    final rows = await db.query('app_settings', where: 'key = ?', whereArgs: [key], limit: 1);
    return rows.isEmpty ? null : rows.first['value'] as String?;
  }

  Future<void> setSetting(String key, String value) async {
    final db = await database;
    await db.insert(
      'app_settings',
      {'key': key, 'value': value},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<Student>> getStudents() async {
    final db = await database;
    final rows = await db.query('students', orderBy: 'id ASC');
    return rows.map(Student.fromMap).toList();
  }

  Future<int> saveStudent(Student student) async {
    final db = await database;
    final map = student.toMap()..remove('id');
    if (student.id == null) {
      return db.insert('students', map);
    }
    await db.update('students', map, where: 'id = ?', whereArgs: [student.id]);
    return student.id!;
  }

  Future<void> deleteStudent(int id) async {
    final db = await database;
    await db.transaction((txn) async {
      await txn.delete('travel_records', where: 'student_id = ?', whereArgs: [id]);
      await txn.delete('students', where: 'id = ?', whereArgs: [id]);
    });
  }

  Future<List<TravelRecord>> getRecords(int studentId) async {
    final db = await database;
    final rows = await db.query(
      'travel_records',
      where: 'student_id = ?',
      whereArgs: [studentId],
      orderBy: 'entry_date DESC, id DESC',
    );
    return rows.map(TravelRecord.fromMap).toList();
  }

  Future<int> saveRecord(TravelRecord record) async {
    final db = await database;
    final map = record.toMap()..remove('id');
    if (record.id == null) return db.insert('travel_records', map);
    await db.update('travel_records', map, where: 'id = ?', whereArgs: [record.id]);
    return record.id!;
  }

  Future<void> deleteRecord(int id) async {
    final db = await database;
    await db.delete('travel_records', where: 'id = ?', whereArgs: [id]);
  }
}

class ResidenceStats {
  final int residenceDays;
  final int absenceDays;
  final int remainingDays;
  final DateTime? projectedCompletion;
  final int currentStayDays;
  final DateTime? currentStayDeadline;
  final int overstayDays;
  final int estimatedFine;

  const ResidenceStats({
    required this.residenceDays,
    required this.absenceDays,
    required this.remainingDays,
    required this.projectedCompletion,
    required this.currentStayDays,
    required this.currentStayDeadline,
    required this.overstayDays,
    required this.estimatedFine,
  });
}

ResidenceStats calculateStats(
  Student student,
  List<TravelRecord> records,
  DateTime today,
) {
  final now = dateOnly(today);
  final start = dateOnly(student.startDate);
  var absence = 0;
  final sorted = [...records]..sort((a, b) => a.entryDate.compareTo(b.entryDate));

  for (var i = 0; i < sorted.length; i++) {
    final record = sorted[i];
    if (record.exitDate == null) continue;
    final exit = dateOnly(record.exitDate!);
    DateTime? nextEntry;
    for (var j = i + 1; j < sorted.length; j++) {
      if (!dateOnly(sorted[j].entryDate).isBefore(exit)) {
        nextEntry = dateOnly(sorted[j].entryDate);
        break;
      }
    }
    final absenceEnd = nextEntry ?? now.add(const Duration(days: 1));
    if (absenceEnd.isAfter(exit)) {
      absence += absenceEnd.difference(exit).inDays;
    }
  }

  if (absence < 0) absence = 0;
  var residence = 0;

  if (student.residenceMode == 'continuous') {
    // Continuous mode counts from the later of the configured start date and the
    // first recorded entry (before that the student was not inside Iran), minus
    // recorded absence days. With no trips recorded, residence is 0.
    if (sorted.isNotEmpty) {
      final firstEntry = dateOnly(sorted.first.entryDate);
      final countStart = firstEntry.isAfter(start) ? firstEntry : start;
      final elapsed =
          now.isBefore(countStart) ? 0 : now.difference(countStart).inDays + 1;
      residence = (elapsed - absence).clamp(0, elapsed);
    }
  } else {
    // Accumulated mode counts only periods explicitly recorded as being in Iran.
    // Entry day counts; exit day does not. An open record counts through today.
    for (final record in sorted) {
      final entry = dateOnly(record.entryDate);
      final endExclusive = record.exitDate == null
          ? now.add(const Duration(days: 1))
          : dateOnly(record.exitDate!);
      if (endExclusive.isAfter(entry)) {
        residence += endExclusive.difference(entry).inDays;
      }
    }
  }

  final remaining = (student.requiredDays - residence).clamp(0, student.requiredDays);
  final projected = student.residenceMode == 'continuous' && sorted.isNotEmpty
      ? now.add(Duration(days: remaining))
      : null;

  final openRecords = sorted.where((r) => r.exitDate == null).toList();
  final current = openRecords.isEmpty ? null : openRecords.last;
  final stayDays = current == null
      ? 0
      : now.difference(dateOnly(current.entryDate)).inDays + 1;
  final deadline = current == null
      ? null
      : dateOnly(current.entryDate).add(Duration(days: student.stayLimitDays - 1));
  final overstay = student.hasPermit || current == null
      ? 0
      : (stayDays - student.stayLimitDays).clamp(0, 1000000);
  return ResidenceStats(
    residenceDays: residence,
    absenceDays: absence,
    remainingDays: remaining,
    projectedCompletion: projected,
    currentStayDays: stayDays,
    currentStayDeadline: deadline,
    overstayDays: overstay,
    estimatedFine: overstay * student.dailyFineToman,
  );
}

class ResidenceTrackerApp extends StatefulWidget {
  final ThemeMode initialThemeMode;
  const ResidenceTrackerApp({super.key, this.initialThemeMode = ThemeMode.light});
  @override
  State<ResidenceTrackerApp> createState() => _ResidenceTrackerAppState();
}

class _ResidenceTrackerAppState extends State<ResidenceTrackerApp> {
  String language = 'ar';
  late ThemeMode themeMode = widget.initialThemeMode;

  void changeLanguage(String value) => setState(() {
        language = value;
        appLanguage = value;
      });

  Future<void> toggleTheme() async {
    final next = themeMode == ThemeMode.dark ? ThemeMode.light : ThemeMode.dark;
    setState(() => themeMode = next);
    try {
      await AppDatabase.instance
          .setSetting('theme_mode', next == ThemeMode.dark ? 'dark' : 'light');
    } catch (_) {}
  }

  ThemeData _buildTheme(Brightness brightness) => ThemeData(
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF167D72),
          brightness: brightness,
        ),
        useMaterial3: true,
        inputDecorationTheme: const InputDecorationTheme(
          border: OutlineInputBorder(),
        ),
      );

  @override
  Widget build(BuildContext context) {
    appLanguage = language;
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Residence Tracker',
      theme: _buildTheme(Brightness.light),
      darkTheme: _buildTheme(Brightness.dark),
      themeMode: themeMode,
      home: Directionality(
        textDirection: language == 'ar' ? ui.TextDirection.rtl : ui.TextDirection.ltr,
        child: StudentHome(
          key: ValueKey(language),
          onChangeLanguage: changeLanguage,
          language: language,
          onToggleTheme: toggleTheme,
        ),
      ),
    );
  }
}

class StudentHome extends StatefulWidget {
  final ValueChanged<String> onChangeLanguage;
  final String language;
  final VoidCallback onToggleTheme;
  const StudentHome({
    super.key,
    required this.onChangeLanguage,
    required this.language,
    required this.onToggleTheme,
  });

  @override
  State<StudentHome> createState() => _StudentHomeState();
}

class _StudentHomeState extends State<StudentHome> {
  List<Student> students = [];
  List<TravelRecord> records = [];
  Student? selected;
  int page = 0;
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _load();
    if (!_updateCheckedThisSession) {
      _updateCheckedThisSession = true;
      Future.delayed(const Duration(seconds: 4), () {
        if (mounted) runUpdateFlow(context, manual: false);
      });
    }
  }

  Future<void> _load({int? selectId}) async {
    final all = await AppDatabase.instance.getStudents();
    Student? active;
    final wanted = selectId ?? selected?.id;
    if (wanted != null) {
      for (final item in all) {
        if (item.id == wanted) {
          active = item;
          break;
        }
      }
    }
    active ??= all.isNotEmpty ? all.first : null;
    final trips = active == null
        ? <TravelRecord>[]
        : await AppDatabase.instance.getRecords(active.id!);
    if (!mounted) return;
    setState(() {
      students = all;
      selected = active;
      records = trips;
      loading = false;
    });
  }

  Future<void> _select(Student student) async {
    await _load(selectId: student.id);
    if (mounted) setState(() => page = 0);
  }

  Future<void> _addStudent() async {
    final result = await showStudentDialog(context);
    if (result == null) return;
    final id = await AppDatabase.instance.saveStudent(result);
    await _load(selectId: id);
    if (mounted) setState(() => page = 0);
  }

  Future<void> _editStudent() async {
    final current = selected;
    if (current == null) return;
    final result = await showStudentDialog(context, student: current);
    if (result == null) return;
    await AppDatabase.instance.saveStudent(result);
    await _load(selectId: current.id);
  }

  Future<void> _togglePermit() async {
    final current = selected;
    if (current == null) return;
    final updated = Student(
      id: current.id,
      name: current.name,
      startDate: current.startDate,
      requiredMonths: current.requiredMonths,
      leaveAllowance: current.leaveAllowance,
      residenceMode: current.residenceMode,
      studyEndDate: current.studyEndDate,
      hasPermit: !current.hasPermit,
      stayLimitDays: current.stayLimitDays,
      dailyFineToman: current.dailyFineToman,
    );
    await AppDatabase.instance.saveStudent(updated);
    await _load(selectId: updated.id);
  }

  Future<void> _deleteStudent() async {
    final current = selected;
    if (current == null) return;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Delete student profile?')),
        content: Text(tr('This permanently deletes this student and all of this student’s travel records.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Delete'))),
        ],
      ),
    );
    if (ok != true) return;
    await AppDatabase.instance.deleteStudent(current.id!);
    await _load();
  }

  Future<void> _addTrip([TravelRecord? record]) async {
    final current = selected;
    if (current == null) return;
    final result = await showTravelDialog(context, current.id!, record: record);
    if (result == null) return;
    await AppDatabase.instance.saveRecord(result);
    await _load(selectId: current.id);
  }

  Future<void> _deleteTrip(TravelRecord record) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Delete travel record?')),
        content: Text(tr('This travel record will be permanently deleted.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text(tr('Delete'))),
        ],
      ),
    );
    if (ok == true) {
      await AppDatabase.instance.deleteRecord(record.id!);
      await _load(selectId: selected?.id);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (selected == null) {
      return Scaffold(
        appBar: AppBar(actions: [_themeButton(context), const SizedBox(width: 8)]),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Card(
                child: Padding(
                  padding: const EdgeInsets.all(30),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          ChoiceChip(
                            label: const Text('العربية'),
                            selected: widget.language == 'ar',
                            onSelected: (_) => widget.onChangeLanguage('ar'),
                          ),
                          const SizedBox(width: 10),
                          ChoiceChip(
                            label: const Text('English'),
                            selected: widget.language == 'en',
                            onSelected: (_) => widget.onChangeLanguage('en'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 22),
                      Icon(Icons.flight_takeoff, size: 58, color: Theme.of(context).colorScheme.primary),
                      const SizedBox(height: 18),
                      Text(
                        tr('Welcome'),
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        tr('Create your student profile to start tracking your residence days and travel history.'),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 24),
                      FilledButton.icon(
                        onPressed: _addStudent,
                        icon: const Icon(Icons.person_add_alt_1),
                        label: Text(tr('Create student profile')),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }

    final wide = MediaQuery.sizeOf(context).width >= 900;
    final pages = [
      DashboardPage(
        student: selected!,
        records: records,
        onAddTrip: () => _addTrip(),
        onEditTrip: (record) => _addTrip(record),
        onTogglePermit: _togglePermit,
      ),
      HistoryPage(
        records: records,
        onAdd: () => _addTrip(),
        onEdit: (record) => _addTrip(record),
        onDelete: _deleteTrip,
      ),
      SettingsPage(
        student: selected!,
        onEdit: _editStudent,
        onDelete: _deleteStudent,
        onChangeLanguage: widget.onChangeLanguage,
        language: widget.language,
      ),
    ];

    return Scaffold(
      appBar: AppBar(
        centerTitle: false,
        title: TextButton.icon(
          onPressed: () => openInstagram(context),
          icon: const InstagramLogo(size: 20),
          label: Text(instagramHandle, textDirection: ui.TextDirection.ltr),
        ),
        actions: [
          _themeButton(context),
          IconButton(
            tooltip: tr('Change language'),
            onPressed: () => widget.onChangeLanguage(widget.language == 'ar' ? 'en' : 'ar'),
            icon: const Icon(Icons.language),
          ),
          PopupMenuButton<int>(
            tooltip: tr('Switch student'),
            icon: const Icon(Icons.people_alt_outlined),
            onSelected: (id) {
              if (id == -1) {
                _addStudent();
              } else {
                _select(students.firstWhere((s) => s.id == id));
              }
            },
            itemBuilder: (context) => [
              ...students.map((s) => PopupMenuItem<int>(
                    value: s.id!,
                    child: Row(children: [
                      Icon(s.id == selected!.id ? Icons.radio_button_checked : Icons.radio_button_unchecked, size: 18),
                      const SizedBox(width: 8),
                      Text(s.name),
                    ]),
                  )),
              const PopupMenuDivider(),
              PopupMenuItem<int>(value: -1, child: Text(tr('Add student'))),
            ],
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'edit') _editStudent();
              if (v == 'delete') _deleteStudent();
            },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'edit', child: Text(tr('Edit current student'))),
              PopupMenuItem(value: 'delete', child: Text(tr('Delete current student'))),
            ],
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: wide
          ? Row(
              children: [
                NavigationRail(
                  extended: true,
                  selectedIndex: page,
                  onDestinationSelected: (v) => setState(() => page = v),
                  destinations: [
                    NavigationRailDestination(icon: const Icon(Icons.dashboard_outlined), selectedIcon: const Icon(Icons.dashboard), label: Text(tr('Dashboard'))),
                    NavigationRailDestination(icon: const Icon(Icons.history), label: Text(tr('Travel history'))),
                    NavigationRailDestination(icon: const Icon(Icons.settings_outlined), label: Text(tr('Settings'))),
                  ],
                ),
                const VerticalDivider(width: 1),
                Expanded(child: pages[page]),
              ],
            )
          : pages[page],
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: page,
              onDestinationSelected: (v) => setState(() => page = v),
              destinations: [
                NavigationDestination(icon: const Icon(Icons.dashboard_outlined), label: tr('Dashboard')),
                NavigationDestination(icon: const Icon(Icons.history), label: tr('History')),
                NavigationDestination(icon: const Icon(Icons.settings_outlined), label: tr('Settings')),
              ],
            ),
    );
  }

  Widget _themeButton(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return IconButton(
      tooltip: dark ? tr('Light mode') : tr('Dark mode'),
      onPressed: widget.onToggleTheme,
      icon: Icon(dark ? Icons.light_mode_outlined : Icons.dark_mode_outlined),
    );
  }
}

String _residenceProgressMood(double progress) {
  if (progress >= 1) return 'Residence completed!';
  if (progress >= 0.8) return 'Almost there';
  if (progress >= 0.6) return 'Great progress';
  if (progress >= 0.4) return 'Halfway there';
  if (progress >= 0.2) return 'Keep going';
  return 'Starting out';
}

String _residenceProgressEmoji(double progress) {
  if (progress >= 1) return '🥳';
  if (progress >= 0.8) return '😄';
  if (progress >= 0.6) return '🙂';
  if (progress >= 0.4) return '😐';
  if (progress >= 0.2) return '😕';
  return '😢';
}

class DashboardPage extends StatelessWidget {
  final Student student;
  final List<TravelRecord> records;
  final VoidCallback onAddTrip;
  final ValueChanged<TravelRecord> onEditTrip;
  final VoidCallback onTogglePermit;

  const DashboardPage({
    super.key,
    required this.student,
    required this.records,
    required this.onAddTrip,
    required this.onEditTrip,
    required this.onTogglePermit,
  });

  @override
  Widget build(BuildContext context) {
    final stats = calculateStats(student, records, DateTime.now());
    final progress = (stats.residenceDays / student.requiredDays).clamp(0.0, 1.0).toDouble();
    final progressMood = _residenceProgressMood(progress);
    final progressEmoji = _residenceProgressEmoji(progress);
    final currentOpen = records.any((r) => r.exitDate == null);
    final theme = Theme.of(context);
    final numbers = tripNumbers(records);

    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('Welcome, ') + student.name, style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 4),
              Text(student.residenceMode == 'continuous' ? tr('Continuous residence plan') : tr('Accumulated residence plan')),
            ]),
          ),
          FilledButton.icon(onPressed: onAddTrip, icon: const Icon(Icons.add), label: Text(tr('Add trip'))),
        ]),
        const SizedBox(height: 20),
        Card(
          child: SwitchListTile(
            secondary: Icon(student.hasPermit ? Icons.verified_user : Icons.gpp_maybe_outlined, size: 30),
            title: Text(tr('Residence permit status'), style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text(student.hasPermit ? tr('Permit is active') : tr('Permit is inactive')),
            value: student.hasPermit,
            onChanged: (_) => onTogglePermit(),
          ),
        ),
        Padding(
          padding: const EdgeInsetsDirectional.only(start: 20, end: 20, bottom: 8),
          child: Text(tr('Tap to activate or deactivate the permit.'), style: theme.textTheme.bodySmall),
        ),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text(progressEmoji, style: const TextStyle(fontSize: 32)),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(tr('Residence progress'), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 2),
                      Text(tr(progressMood), style: theme.textTheme.bodySmall),
                    ],
                  ),
                ),
                Text('${(progress * 100).round()}%', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
              ]),
              const SizedBox(height: 14),
              ClipRRect(borderRadius: BorderRadius.circular(20), child: LinearProgressIndicator(value: progress, minHeight: 12)),
              const SizedBox(height: 12),
              Text('${stats.residenceDays} ${tr('days completed out of')} ${student.requiredDays} ${tr('required days')}'),
              const SizedBox(height: 4),
              Text('${stats.remainingDays} ${tr('days remaining')}'),
            ]),
          ),
        ),
        const SizedBox(height: 16),
        metricRows(context, [
          MetricCard(title: 'Residence days', value: '${stats.residenceDays}', icon: Icons.home_work_outlined),
          if (student.residenceMode == 'continuous')
            MetricCard(title: 'Absence days', value: '${stats.absenceDays}', icon: Icons.flight_takeoff),
          MetricCard(title: 'Required period', value: '${student.requiredMonths} × 30', icon: Icons.flag_outlined),
          if (student.residenceMode == 'continuous')
            MetricCard(title: 'Leave allowance', value: '${student.leaveAllowance}', icon: Icons.beach_access_outlined),
        ]),
        if (student.residenceMode == 'continuous') ...[
          const SizedBox(height: 16),
          InfoCard(
            title: 'Estimated completion',
            icon: Icons.event_available,
            value: stats.projectedCompletion == null ? tr('Not available yet') : dateText(stats.projectedCompletion),
            subtitle: tr('Based on the required residence period and recorded absences.'),
          ),
        ],
        const SizedBox(height: 12),
        if (student.hasPermit)
          InfoCard(
            title: 'Residence permit',
            icon: Icons.verified_user_outlined,
            value: tr('Active'),
            subtitle: tr('The 30-day entry counter and overstay estimate are disabled.'),
          )
        else ...[
          InfoCard(
            title: 'Entry stay counter',
            icon: Icons.timer_outlined,
            value: currentOpen ? '${stats.currentStayDays} / ${student.stayLimitDays}' : tr('No active stay'),
            subtitle: currentOpen
                ? '${tr('Last permitted day:')} ${dateText(stats.currentStayDeadline)}'
                : tr('Add an open travel record to start counting.'),
          ),
          const SizedBox(height: 12),
          InfoCard(
            title: 'Estimated overstay fine',
            icon: Icons.warning_amber_outlined,
            value: '${stats.estimatedFine} ${tr('toman')}',
            subtitle: '${stats.overstayDays} ${tr('overstay days')} × ${student.dailyFineToman} ${tr('per day')}',
            warning: stats.overstayDays > 0,
          ),
        ],
        const SizedBox(height: 20),
        Text(tr('Recent travel'), style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        if (records.isEmpty)
          Card(child: Padding(padding: const EdgeInsets.all(20), child: Text(tr('No travel records yet. Add your first entry.')))),
        ...records.take(4).map((r) => Card(
              child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.flight)),
                title: Text('${tr('Trip')} ${numbers[r.id] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: travelDetails(r),
                trailing: IconButton(
                  tooltip: tr('Edit'),
                  onPressed: () => onEditTrip(r),
                  icon: const Icon(Icons.edit_outlined),
                ),
              ),
            )),
      ],
    );
  }
}

/// Lays the metric cards out in rows; cards in an incomplete last row stretch
/// to fill the remaining width.
Widget metricRows(BuildContext context, List<Widget> cards) {
  final width = MediaQuery.sizeOf(context).width;
  final columns = width > 1050 ? 4 : width > 650 ? 2 : 1;
  final rows = <Widget>[];
  for (var i = 0; i < cards.length; i += columns) {
    final chunk = cards.skip(i).take(columns).toList();
    if (rows.isNotEmpty) rows.add(const SizedBox(height: 12));
    rows.add(SizedBox(
      height: 124,
      child: Row(children: [
        for (var j = 0; j < chunk.length; j++) ...[
          if (j > 0) const SizedBox(width: 12),
          Expanded(child: chunk[j]),
        ],
      ]),
    ));
  }
  return Column(children: rows);
}

/// Days spent inside Iran during one trip. Same convention as the totals:
/// the entry day counts, the exit day does not; an open stay counts through today.
int tripDaysInIran(TravelRecord r) {
  final entry = dateOnly(r.entryDate);
  if (r.exitDate == null) {
    final today = dateOnly(DateTime.now());
    return today.isBefore(entry) ? 0 : today.difference(entry).inDays + 1;
  }
  final d = dateOnly(r.exitDate!).difference(entry).inDays;
  return d < 0 ? 0 : d;
}

/// Sequential trip numbers by entry date (oldest = 1), keyed by record id.
Map<int, int> tripNumbers(List<TravelRecord> records) {
  final sorted = [...records]
    ..sort((a, b) {
      final c = a.entryDate.compareTo(b.entryDate);
      return c != 0 ? c : (a.id ?? 0).compareTo(b.id ?? 0);
    });
  return {
    for (var i = 0; i < sorted.length; i++)
      if (sorted[i].id != null) sorted[i].id!: i + 1,
  };
}

/// Shows dates, days in Iran, page numbers, times and the note of a trip.
Widget travelDetails(TravelRecord r) {
  final lines = <String>[
    '${tr('Entry date to Iran')}: ${dateText(r.entryDate)}',
    '${tr('Exit date from Iran')}: ${r.exitDate == null ? tr('Ongoing') : dateText(r.exitDate)}',
    '${tr('Days in Iran')}: ${tripDaysInIran(r)} ${tr('day(s)')}',
    if (r.passportPage.isNotEmpty) '${tr('Entry page')}: ${r.passportPage}',
    if (r.entryTime.isNotEmpty) '${tr('Entry time')}: ${r.entryTime}',
    if (r.exitDate != null && r.exitPassportPage.isNotEmpty) '${tr('Exit page')}: ${r.exitPassportPage}',
    if (r.exitDate != null && r.exitTime.isNotEmpty) '${tr('Exit time')}: ${r.exitTime}',
    if (r.note.isNotEmpty) '${tr('Note')}: ${r.note}',
  ];
  if (lines.isEmpty) return Text(tr('Travel record'));
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [for (final line in lines) Text(line)],
  );
}

class HistoryPage extends StatelessWidget {
  final List<TravelRecord> records;
  final VoidCallback onAdd;
  final ValueChanged<TravelRecord> onEdit;
  final ValueChanged<TravelRecord> onDelete;

  const HistoryPage({
    super.key,
    required this.records,
    required this.onAdd,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final numbers = tripNumbers(records);
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Row(children: [
          Expanded(child: Text(tr('Travel history'), style: Theme.of(context).textTheme.headlineSmall)),
          FilledButton.icon(onPressed: onAdd, icon: const Icon(Icons.add), label: Text(tr('Add trip'))),
        ]),
        const SizedBox(height: 12),
        if (records.isEmpty)
          Card(child: Padding(padding: const EdgeInsets.all(20), child: Text(tr('No records yet')))),
        ...records.map((r) => Card(
              child: ListTile(
                leading: const CircleAvatar(child: Icon(Icons.flight)),
                title: Text('${tr('Trip')} ${numbers[r.id] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: travelDetails(r),
                trailing: PopupMenuButton<String>(
                  onSelected: (v) => v == 'edit' ? onEdit(r) : onDelete(r),
                  itemBuilder: (_) => [
                    PopupMenuItem(value: 'edit', child: Text(tr('Edit'))),
                    PopupMenuItem(value: 'delete', child: Text(tr('Delete'))),
                  ],
                ),
              ),
            )),
      ],
    );
  }
}

class SettingsPage extends StatelessWidget {
  final Student student;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final ValueChanged<String> onChangeLanguage;
  final String language;

  const SettingsPage({
    super.key,
    required this.student,
    required this.onEdit,
    required this.onDelete,
    required this.onChangeLanguage,
    required this.language,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(tr('Settings'), style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 12),
        Card(
          child: Column(children: [
            ListTile(
              leading: const Icon(Icons.person_outline),
              title: Text(student.name),
              subtitle: Text(tr('Student profile')),
              trailing: const Icon(Icons.edit),
              onTap: onEdit,
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.calendar_month),
              title: Text(tr('Residence start date')),
              subtitle: Text(dateText(student.startDate)),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const Icon(Icons.language),
              title: Text(tr('Language')),
              subtitle: Text(language == 'ar' ? tr('Arabic') : tr('English')),
              onTap: () => _languageDialog(context),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        Card(
          child: Column(children: [
            ListTile(
              leading: const Icon(Icons.code),
              title: Text(tr('Developer')),
              subtitle: Text(appLanguage == 'ar' ? developerNameAr : developerNameEn),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const InstagramLogo(size: 26),
              title: Text(instagramHandle, textDirection: ui.TextDirection.ltr, textAlign: TextAlign.start),
              subtitle: Text(tr('Instagram')),
              trailing: const Icon(Icons.open_in_new),
              onTap: () => openInstagram(context),
            ),
            const Divider(height: 1),
            ListTile(
              leading: const FaIcon(FontAwesomeIcons.github),
              title: const Text(githubHandle, textDirection: ui.TextDirection.ltr, textAlign: TextAlign.start),
              subtitle: const Text('GitHub'),
              trailing: const Icon(Icons.open_in_new),
              onTap: () => openGitHub(context),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        Card(
          child: ListTile(
            leading: const Icon(Icons.system_update_alt),
            title: Text(tr('Check for updates')),
            subtitle: Text('${tr('Version')} $appVersion'),
            onTap: () => runUpdateFlow(context, manual: true),
          ),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(onPressed: onEdit, icon: const Icon(Icons.edit), label: Text(tr('Edit student'))),
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: onDelete,
          icon: const Icon(Icons.delete_outline),
          label: Text(tr('Delete current student')),
          style: TextButton.styleFrom(foregroundColor: Theme.of(context).colorScheme.error),
        ),
      ],
    );
  }

  void _languageDialog(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('Language')),
        content: RadioGroup<String>(
          groupValue: language,
          onChanged: (v) {
            Navigator.pop(ctx);
            if (v != null) onChangeLanguage(v);
          },
          child: const Column(mainAxisSize: MainAxisSize.min, children: [
            RadioListTile<String>(value: 'ar', title: Text('العربية')),
            RadioListTile<String>(value: 'en', title: Text('English')),
          ]),
        ),
      ),
    );
  }
}

class MetricCard extends StatelessWidget {
  final String title;
  final String value;
  final IconData icon;
  const MetricCard({super.key, required this.title, required this.value, required this.icon});

  @override
  Widget build(BuildContext context) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            Icon(icon, size: 28, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.center, children: [
                Text(tr(title), maxLines: 2, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.bodySmall),
                const SizedBox(height: 4),
                Text(value, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold)),
              ]),
            ),
          ]),
        ),
      );
}

class InfoCard extends StatelessWidget {
  final String title;
  final IconData icon;
  final String value;
  final String subtitle;
  final bool warning;
  const InfoCard({
    super.key,
    required this.title,
    required this.icon,
    required this.value,
    required this.subtitle,
    this.warning = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = warning ? Theme.of(context).colorScheme.error : Theme.of(context).colorScheme.primary;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, color: color, size: 28),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr(title), style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 5),
              Text(value, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold, color: warning ? color : null)),
              const SizedBox(height: 3),
              Text(tr(subtitle), style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
            ]),
          ),
        ]),
      ),
    );
  }
}

Future<Student?> showStudentDialog(BuildContext context, {Student? student}) async {
  final formKey = GlobalKey<FormState>();
  final name = TextEditingController(text: student?.name ?? '');
  final months = TextEditingController(text: '${student?.requiredMonths ?? 9}');
  final leave = TextEditingController(text: '${student?.leaveAllowance ?? 60}');
  final stayLimit = TextEditingController(text: '${student?.stayLimitDays ?? 30}');
  final fine = TextEditingController(text: '${student?.dailyFineToman ?? 500}');
  DateTime startDate = student?.startDate ?? DateTime.now();
  DateTime? studyEndDate = student?.studyEndDate;
  String mode = student?.residenceMode ?? 'continuous';
  bool permit = student?.hasPermit ?? false;

  return showDialog<Student>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(student == null ? tr('Create student profile') : tr('Edit student')),
        content: SizedBox(
          width: (MediaQuery.sizeOf(ctx).width - 80).clamp(280.0, 460.0).toDouble(),
          child: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextFormField(
                  controller: name,
                  decoration: InputDecoration(labelText: tr('Name')),
                  validator: (v) => (v == null || v.trim().isEmpty) ? tr('Please enter a name.') : null,
                ),
                const SizedBox(height: 12),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Residence start date')),
                  subtitle: Text(dateText(startDate)),
                  trailing: const Icon(Icons.calendar_month),
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: startDate,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (picked != null) setLocal(() => startDate = picked);
                  },
                ),
                DropdownButtonFormField<String>(
                  initialValue: mode,
                  decoration: InputDecoration(labelText: tr('Residence mode')),
                  items: [
                    DropdownMenuItem(value: 'continuous', child: Text(tr('Continuous'))),
                    DropdownMenuItem(value: 'accumulated', child: Text(tr('Accumulated'))),
                  ],
                  onChanged: (v) => setLocal(() {
                    if (v == null || v == mode) return;
                    mode = v;
                    // Default required period per mode; still editable afterwards.
                    months.text = v == 'continuous' ? '9' : '6';
                  }),
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: months,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: tr('Required months')),
                  validator: (v) => int.tryParse(v ?? '') == null || int.parse(v!) <= 0 ? tr('Invalid number.') : null,
                ),
                if (mode == 'continuous') ...[
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: leave,
                    keyboardType: TextInputType.number,
                    decoration: InputDecoration(labelText: tr('Leave allowance (days)')),
                    validator: (v) => int.tryParse(v ?? '') == null || int.parse(v!) < 0 ? tr('Invalid number.') : null,
                  ),
                ],
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Study end date (optional)')),
                  subtitle: Text(dateText(studyEndDate)),
                  trailing: const Icon(Icons.event),
                  onTap: () async {
                    final picked = await showDatePicker(
                      context: ctx,
                      initialDate: studyEndDate ?? startDate,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (picked != null) setLocal(() => studyEndDate = picked);
                  },
                ),
                TextFormField(
                  controller: stayLimit,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: tr('30-day stay limit')),
                  validator: (v) => int.tryParse(v ?? '') == null || int.parse(v!) <= 0 ? tr('Invalid number.') : null,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: fine,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(labelText: tr('Daily fine estimate (toman)')),
                  validator: (v) => int.tryParse(v ?? '') == null || int.parse(v!) < 0 ? tr('Invalid number.') : null,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Residence permit status')),
                  value: permit,
                  onChanged: (v) => setLocal(() => permit = v),
                ),
              ]),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.pop(
                ctx,
                Student(
                  id: student?.id,
                  name: name.text.trim(),
                  startDate: startDate,
                  requiredMonths: int.parse(months.text),
                  leaveAllowance: int.parse(leave.text),
                  residenceMode: mode,
                  studyEndDate: studyEndDate,
                  hasPermit: permit,
                  stayLimitDays: int.parse(stayLimit.text),
                  dailyFineToman: int.parse(fine.text),
                ),
              );
            },
            child: Text(tr('Save')),
          ),
        ],
      ),
    ),
  );
}

Future<TravelRecord?> showTravelDialog(
  BuildContext context,
  int studentId, {
  TravelRecord? record,
}) async {
  final formKey = GlobalKey<FormState>();
  final entryPassport = TextEditingController(text: record?.passportPage ?? '');
  final entryTime = TextEditingController(text: record?.entryTime ?? '');
  final exitPassport = TextEditingController(text: record?.exitPassportPage ?? '');
  final exitTime = TextEditingController(text: record?.exitTime ?? '');
  final note = TextEditingController(text: record?.note ?? '');
  DateTime entryDate = record?.entryDate ?? DateTime.now();
  DateTime? exitDate = record?.exitDate;
  // An existing record without an exit date is an open stay.
  bool stillInside = record != null && record.exitDate == null;
  final entryPageFocus = FocusNode();
  final exitPageFocus = FocusNode();
  // After a date is picked, jump straight to its page-number field.
  void focusAfterPick(FocusNode node) =>
      WidgetsBinding.instance.addPostFrameCallback((_) => node.requestFocus());

  Future<DateTime?> chooseDate(BuildContext ctx, DateTime initial) => showDatePicker(
        context: ctx,
        initialDate: initial,
        firstDate: DateTime(2000),
        lastDate: DateTime(2100),
      );

  return showDialog<TravelRecord>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(record == null ? tr('Add trip') : tr('Edit travel record')),
        content: SizedBox(
          width: (MediaQuery.sizeOf(ctx).width - 80).clamp(280.0, 440.0).toDouble(),
          child: Form(
            key: formKey,
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Entry date to Iran')),
                  subtitle: Text(dateText(entryDate)),
                  trailing: const Icon(Icons.login),
                  onTap: () async {
                    final picked = await chooseDate(ctx, entryDate);
                    if (picked != null) {
                      setLocal(() => entryDate = picked);
                      focusAfterPick(entryPageFocus);
                    }
                  },
                ),
                TextField(controller: entryPassport, focusNode: entryPageFocus, decoration: InputDecoration(labelText: tr('Entry passport page (optional)'))),
                const SizedBox(height: 12),
                TextField(controller: entryTime, decoration: InputDecoration(labelText: tr('Entry time (optional)'), hintText: 'HH:mm')),
                const SizedBox(height: 4),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('Still inside Iran'), style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(tr('Open stay: no exit date or exit page will be recorded.')),
                  value: stillInside,
                  onChanged: (v) => setLocal(() => stillInside = v),
                ),
                if (!stillInside) ...[
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(tr('Exit date from Iran')),
                    subtitle: Text(dateText(exitDate)),
                    trailing: const Icon(Icons.logout),
                    onTap: () async {
                      final picked = await chooseDate(ctx, exitDate ?? entryDate);
                      if (picked != null) {
                        setLocal(() => exitDate = picked);
                        focusAfterPick(exitPageFocus);
                      }
                    },
                  ),
                  TextField(controller: exitPassport, focusNode: exitPageFocus, decoration: InputDecoration(labelText: tr('Exit passport page (optional)'))),
                  const SizedBox(height: 12),
                  TextField(controller: exitTime, decoration: InputDecoration(labelText: tr('Exit time (optional)'), hintText: 'HH:mm')),
                ],
                const SizedBox(height: 12),
                TextField(controller: note, decoration: InputDecoration(labelText: tr('Note (optional)'))),
              ]),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: Text(tr('Cancel'))),
          FilledButton(
            onPressed: () {
              if (!stillInside) {
                if (exitDate == null) {
                  ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(tr('Please choose an exit date.'))));
                  return;
                }
                if (dateOnly(exitDate!).isBefore(dateOnly(entryDate))) {
                  ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text(tr('Please enter valid values.'))));
                  return;
                }
              }
              Navigator.pop(
                ctx,
                TravelRecord(
                  id: record?.id,
                  studentId: studentId,
                  entryDate: entryDate,
                  entryTime: entryTime.text.trim(),
                  exitDate: stillInside ? null : exitDate,
                  exitTime: stillInside ? '' : exitTime.text.trim(),
                  passportPage: entryPassport.text.trim(),
                  exitPassportPage: stillInside ? '' : exitPassport.text.trim(),
                  note: note.text.trim(),
                ),
              );
            },
            child: Text(tr('Save')),
          ),
        ],
      ),
    ),
  );
}
