import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String kApiBaseUrl = 'http://10.0.2.2:8000';

void main() {
  runApp(const KlipaApp());
}

class KlipaApp extends StatelessWidget {
  const KlipaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Клипа',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF1B6B5A)),
        useMaterial3: true,
      ),
      home: const KlipaRootScreen(),
    );
  }
}

enum VerificationStatus { pending, verified, rejected }

class ClientProfile {
  final String companyName;
  final String eik;
  final String contactName;
  final String email;
  VerificationStatus verificationStatus;
  String? accountantName;

  ClientProfile({
    required this.companyName,
    required this.eik,
    required this.contactName,
    required this.email,
    this.verificationStatus = VerificationStatus.pending,
    this.accountantName,
  });

  Map<String, dynamic> toJson() => {
        'companyName': companyName,
        'eik': eik,
        'contactName': contactName,
        'email': email,
        'verificationStatus': verificationStatus.name,
        'accountantName': accountantName,
      };

  factory ClientProfile.fromJson(Map<String, dynamic> json) {
    final statusStr = json['verificationStatus'] as String? ?? 'pending';
    final status = VerificationStatus.values.firstWhere(
      (e) => e.name == statusStr,
      orElse: () => VerificationStatus.pending,
    );
    return ClientProfile(
      companyName: json['companyName'] as String? ?? '',
      eik: json['eik'] as String? ?? '',
      contactName: json['contactName'] as String? ?? '',
      email: json['email'] as String? ?? '',
      verificationStatus: status,
      accountantName: json['accountantName'] as String?,
    );
  }
}

enum DocStatus { pendingUpload, sent, reviewed, needsRetake }

class InvoiceMessage {
  final String id;
  final String imagePath;
  final String note;
  final DateTime createdAt;
  DocStatus status;
  final int qualityScore;
  final String? accountantNote;

  InvoiceMessage({
    required this.id,
    required this.imagePath,
    required this.note,
    required this.createdAt,
    required this.status,
    required this.qualityScore,
    this.accountantNote,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'imagePath': imagePath,
        'note': note,
        'createdAt': createdAt.toIso8601String(),
        'status': status.name,
        'qualityScore': qualityScore,
        'accountantNote': accountantNote,
      };

  factory InvoiceMessage.fromJson(Map<String, dynamic> json) {
    final statusStr = json['status'] as String? ?? 'pendingUpload';
    final status = DocStatus.values.firstWhere(
      (e) => e.name == statusStr,
      orElse: () => DocStatus.pendingUpload,
    );
    return InvoiceMessage(
      id: json['id'] as String,
      imagePath: json['imagePath'] as String,
      note: json['note'] as String? ?? '',
      createdAt: DateTime.tryParse(json['createdAt'] as String? ?? '') ??
          DateTime.now(),
      status: status,
      qualityScore: json['qualityScore'] as int? ?? 0,
      accountantNote: json['accountantNote'] as String?,
    );
  }
}

class LocalStorageService {
  static const String _profileKey = 'klipa_client_profile_v1';
  static const String _messagesKey = 'klipa_messages_v1';

  Future<ClientProfile?> loadProfile() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_profileKey);
    if (raw == null || raw.isEmpty) return null;
    return ClientProfile.fromJson(jsonDecode(raw) as Map<String, dynamic>);
  }

  Future<void> saveProfile(ClientProfile? profile) async {
    final prefs = await SharedPreferences.getInstance();
    if (profile == null) {
      await prefs.remove(_profileKey);
    } else {
      await prefs.setString(_profileKey, jsonEncode(profile.toJson()));
    }
  }

  Future<List<InvoiceMessage>> loadMessages() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_messagesKey);
    if (raw == null || raw.isEmpty) return [];
    final list = jsonDecode(raw) as List<dynamic>;
    return list
        .map((item) => InvoiceMessage.fromJson(item as Map<String, dynamic>))
        .toList();
  }

  Future<void> saveMessages(List<InvoiceMessage> messages) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(messages.map((m) => m.toJson()).toList());
    await prefs.setString(_messagesKey, encoded);
  }
}

class KlipaApiService {
  final String baseUrl;
  KlipaApiService({this.baseUrl = kApiBaseUrl});

  Future<void> registerClient(ClientProfile profile) async {
    final uri = Uri.parse('$baseUrl/api/clients/register');
    final resp = await http.post(
      uri,
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'company_name': profile.companyName,
        'eik': profile.eik,
        'contact_name': profile.contactName,
        'email': profile.email,
      }),
    );
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('Грешка при регистрация (${resp.statusCode})');
    }
  }

  Future<Map<String, dynamic>> fetchClientStatus(String eik) async {
    final uri = Uri.parse('$baseUrl/api/clients/$eik/status');
    final resp = await http.get(uri);
    if (resp.statusCode != 200) {
      throw Exception('Неуспешна проверка на статус (${resp.statusCode})');
    }
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  Future<void> uploadDocument({
    required ClientProfile profile,
    required InvoiceMessage message,
  }) async {
    final uri = Uri.parse('$baseUrl/api/documents/upload');
    final request = http.MultipartRequest('POST', uri)
      ..fields['eik'] = profile.eik
      ..fields['company_name'] = profile.companyName
      ..fields['note'] = message.note
      ..fields['quality_score'] = message.qualityScore.toString()
      ..files.add(await http.MultipartFile.fromPath('file', message.imagePath));

    final streamed = await request.send();
    final resp = await http.Response.fromStream(streamed);
    if (resp.statusCode < 200 || resp.statusCode >= 300) {
      throw Exception('Грешка при изпращане (${resp.statusCode})');
    }
  }
}

class QualityCheckResult {
  final bool isAcceptable;
  final int score;
  final String feedback;

  QualityCheckResult({
    required this.isAcceptable,
    required this.score,
    required this.feedback,
  });
}

class KlipaRootScreen extends StatefulWidget {
  const KlipaRootScreen({super.key});

  @override
  State<KlipaRootScreen> createState() => _KlipaRootScreenState();
}

class _KlipaRootScreenState extends State<KlipaRootScreen> {
  final LocalStorageService _storage = LocalStorageService();
  final KlipaApiService _api = KlipaApiService();

  ClientProfile? _profile;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _initSession();
  }

  Future<void> _initSession() async {
    final savedProfile = await _storage.loadProfile();
    if (savedProfile != null) {
      try {
        final remote = await _api.fetchClientStatus(savedProfile.eik);
        final remoteStatus = remote['status'] as String? ?? 'pending';
        savedProfile.verificationStatus = VerificationStatus.values.firstWhere(
          (e) => e.name == remoteStatus,
          orElse: () => savedProfile.verificationStatus,
        );
        savedProfile.accountantName =
            remote['accountant_name'] as String? ?? savedProfile.accountantName;
        await _storage.saveProfile(savedProfile);
      } catch (_) {}
    }

    if (!mounted) return;
    setState(() {
      _profile = savedProfile;
      _isLoading = false;
    });
  }

  Future<void> _handleRegistered(ClientProfile profile) async {
    await _storage.saveProfile(profile);
    setState(() => _profile = profile);
    try {
      await _api.registerClient(profile);
    } catch (_) {}
  }

  Future<void> _handleVerified(String accountantLabel) async {
    if (_profile == null) return;
    _profile!.verificationStatus = VerificationStatus.verified;
    _profile!.accountantName = accountantLabel;
    await _storage.saveProfile(_profile);
    setState(() {});
  }

  Future<void> _handleResetProfile() async {
    await _storage.saveProfile(null);
    await _storage.saveMessages([]);
    setState(() => _profile = null);
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    if (_profile == null) {
      return CompanyRegistrationScreen(onRegistered: _handleRegistered);
    }

    if (_profile!.verificationStatus != VerificationStatus.verified) {
      return VerificationWaitingScreen(
        profile: _profile!,
        api: _api,
        onVerified: _handleVerified,
        onResetProfile: _handleResetProfile,
      );
    }

    return KlipaChatScreen(
      profile: _profile!,
      storage: _storage,
      api: _api,
      onResetProfile: _handleResetProfile,
    );
  }
}

class CompanyRegistrationScreen extends StatefulWidget {
  final Future<void> Function(ClientProfile profile) onRegistered;

  const CompanyRegistrationScreen({super.key, required this.onRegistered});

  @override
  State<CompanyRegistrationScreen> createState() =>
      _CompanyRegistrationScreenState();
}

class _CompanyRegistrationScreenState extends State<CompanyRegistrationScreen> {
  final _formKey = GlobalKey<FormState>();
  final _companyCtrl = TextEditingController();
  final _eikCtrl = TextEditingController();
  final _contactCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  bool _submitting = false;

  @override
  void dispose() {
    _companyCtrl.dispose();
    _eikCtrl.dispose();
    _contactCtrl.dispose();
    _emailCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _submitting = true);

    final profile = ClientProfile(
      companyName: _companyCtrl.text.trim(),
      eik: _eikCtrl.text.trim(),
      contactName: _contactCtrl.text.trim(),
      email: _emailCtrl.text.trim(),
      verificationStatus: VerificationStatus.pending,
    );

    await widget.onRegistered(profile);
    if (mounted) setState(() => _submitting = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Клипа — Нов фирмен профил')),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Form(
          key: _formKey,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Text(
                'Добре дошли в Клипа',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              const Text(
                'Въведи данните на фирмата. След потвърждение от твоя счетоводител ще можеш да изпращаш документи директно.',
              ),
              const SizedBox(height: 20),
              TextFormField(
                controller: _companyCtrl,
                decoration: const InputDecoration(
                  labelText: 'Фирма *',
                  hintText: 'Напр. Алфа Трейд ЕООД',
                  border: OutlineInputBorder(),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Въведи име на фирма' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _eikCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'ЕИК / БУЛСТАТ *',
                  hintText: '9 или 13 цифри',
                  border: OutlineInputBorder(),
                ),
                validator: (v) {
                  final clean = (v ?? '').trim();
                  if (!RegExp(r'^\d{9}(\d{4})?$').hasMatch(clean)) {
                    return 'Въведи валиден ЕИК от 9 или 13 цифри';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _contactCtrl,
                decoration: const InputDecoration(
                  labelText: 'Име за контакт *',
                  border: OutlineInputBorder(),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Въведи име за контакт' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _emailCtrl,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(
                  labelText: 'Имейл *',
                  border: OutlineInputBorder(),
                ),
                validator: (v) {
                  final val = (v ?? '').trim();
                  if (!val.contains('@') || !val.contains('.')) {
                    return 'Въведи валиден имейл';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 22),
              FilledButton.icon(
                onPressed: _submitting ? null : _submit,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                ),
                icon: const Icon(Icons.arrow_forward),
                label: Text(_submitting
                    ? 'Изпращане...'
                    : 'Продължи към заявка за достъп'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class VerificationWaitingScreen extends StatefulWidget {
  final ClientProfile profile;
  final KlipaApiService api;
  final Future<void> Function(String accountantLabel) onVerified;
  final Future<void> Function() onResetProfile;

  const VerificationWaitingScreen({
    super.key,
    required this.profile,
    required this.api,
    required this.onVerified,
    required this.onResetProfile,
  });

  @override
  State<VerificationWaitingScreen> createState() =>
      _VerificationWaitingScreenState();
}

class _VerificationWaitingScreenState extends State<VerificationWaitingScreen> {
  bool _checkingServer = false;
  String? _infoMessage;

  Future<void> _checkServerVerification() async {
    setState(() {
      _checkingServer = true;
      _infoMessage = null;
    });

    try {
      await widget.api.registerClient(widget.profile);
      final data = await widget.api.fetchClientStatus(widget.profile.eik);
      final status = data['status'] as String? ?? 'pending';
      if (status == 'verified') {
        final acc = data['accountant_name'] as String? ?? 'Счетоводен екип';
        await widget.onVerified(acc);
        return;
      }
      setState(() {
        _infoMessage =
            'Счетоводителят все още не е потвърдил достъпа. Опитай пак след малко.';
      });
    } catch (_) {
      setState(() {
        _infoMessage =
            'Няма връзка със сървъра в момента. Можеш да провериш пак или да тестваш локално.';
      });
    } finally {
      if (mounted) setState(() => _checkingServer = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Клипа — Достъп'),
        actions: [
          TextButton(
            onPressed: widget.onResetProfile,
            child: const Text('Смени фирма'),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.lock_clock, color: Colors.orange[800]),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Очаква одобрение от счетоводител',
                            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 20),
                    Text('Фирма: ${widget.profile.companyName}',
                        style: const TextStyle(fontWeight: FontWeight.w500)),
                    const SizedBox(height: 4),
                    Text('ЕИК: ${widget.profile.eik}'),
                    Text('Контакт: ${widget.profile.contactName}'),
                    Text('Имейл: ${widget.profile.email}'),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _checkingServer ? null : _checkServerVerification,
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              icon: const Icon(Icons.refresh),
              label: Text(_checkingServer
                  ? 'Проверявам...'
                  : 'Провери дали достъпът е одобрен'),
            ),
            if (_infoMessage != null) ...[
              const SizedBox(height: 12),
              Text(_infoMessage!, style: TextStyle(color: Colors.grey[800])),
            ],
            const Spacer(),
            OutlinedButton(
              onPressed: () => widget.onVerified('Потвърден профил'),
              child: const Text('Тестов режим: Отключи чата без сървър'),
            ),
          ],
        ),
      ),
    );
  }
}

class KlipaChatScreen extends StatefulWidget {
  final ClientProfile profile;
  final LocalStorageService storage;
  final KlipaApiService api;
  final Future<void> Function() onResetProfile;

  const KlipaChatScreen({
    super.key,
    required this.profile,
    required this.storage,
    required this.api,
    required this.onResetProfile,
  });

  @override
  State<KlipaChatScreen> createState() => _KlipaChatScreenState();
}

class _KlipaChatScreenState extends State<KlipaChatScreen> {
  final ImagePicker _picker = ImagePicker();
  List<InvoiceMessage> _messages = [];
  bool _isChecking = false;

  static const List<String> _quickNotes = [
    'В брой',
    'Карта / Банка',
    'Гориво',
    'Аванс',
    'За уточнение',
  ];

  @override
  void initState() {
    super.initState();
    _loadSavedMessages();
  }

  Future<void> _loadSavedMessages() async {
    final loaded = await widget.storage.loadMessages();
    if (!mounted) return;
    setState(() => _messages = loaded);
    for (final msg in List<InvoiceMessage>.from(loaded)) {
      if (msg.status == DocStatus.pendingUpload) {
        await _syncMessage(msg);
      }
    }
  }

  Future<void> _syncMessage(InvoiceMessage msg) async {
    try {
      await widget.api.uploadDocument(profile: widget.profile, message: msg);
      msg.status = DocStatus.sent;
      await widget.storage.saveMessages(_messages);
      if (mounted) setState(() {});
    } catch (_) {
      await widget.storage.saveMessages(_messages);
    }
  }

  Future<QualityCheckResult> _analyzeImageQuality(File file) async {
    final bytes = await file.readAsBytes();
    final decoded = img.decodeImage(bytes);
    if (decoded == null) {
      return QualityCheckResult(
        isAcceptable: false,
        score: 0,
        feedback: 'Файлът не може да се отвори.',
      );
    }

    final resized = img.copyResize(decoded, width: 600);
    final gray = img.grayscale(resized);

    double sumBrightness = 0;
    int pixelCount = 0;
    for (int y = 0; y < gray.height; y++) {
      for (int x = 0; x < gray.width; x++) {
        sumBrightness += gray.getPixel(x, y).r;
        pixelCount++;
      }
    }
    final avgBrightness = sumBrightness / max(1, pixelCount);

    double sumLap = 0;
    double sumLapSq = 0;
    int edgeCount = 0;
    for (int y = 1; y < gray.height - 1; y++) {
      for (int x = 1; x < gray.width - 1; x++) {
        final center = gray.getPixel(x, y).r.toDouble();
        final top = gray.getPixel(x, y - 1).r.toDouble();
        final bottom = gray.getPixel(x, y + 1).r.toDouble();
        final left = gray.getPixel(x - 1, y).r.toDouble();
        final right = gray.getPixel(x + 1, y).r.toDouble();

        final lap = (top + bottom + left + right) - 4 * center;
        sumLap += lap;
        sumLapSq += lap * lap;
        edgeCount++;
      }
    }

    final meanLap = sumLap / max(1, edgeCount);
    final variance = (sumLapSq / max(1, edgeCount)) - (meanLap * meanLap);

    if (avgBrightness < 55) {
      return QualityCheckResult(
        isAcceptable: false,
        score: 35,
        feedback: 'Тъмна снимка — снимай на по-добра светлина.',
      );
    }
    if (variance < 120) {
      return QualityCheckResult(
        isAcceptable: false,
        score: 45,
        feedback: 'Леко размазано — пробвай по-стабилен кадър.',
      );
    }

    final normalizedScore = min(100, max(70, (variance / 8).round()));
    return QualityCheckResult(
      isAcceptable: true,
      score: normalizedScore,
      feedback: 'Ясна снимка — текстът е четим.',
    );
  }

  Future<void> _captureDocument(ImageSource source) async {
    final XFile? picked = await _picker.pickImage(
      source: source,
      imageQuality: 92,
    );
    if (picked == null) return;

    setState(() => _isChecking = true);
    final file = File(picked.path);
    final quality = await _analyzeImageQuality(file);
    setState(() => _isChecking = false);

    if (!mounted) return;
    _showApprovalSheet(file, quality);
  }

  void _appendQuickNote(TextEditingController controller, String tag) {
    final current = controller.text.trim();
    if (current.isEmpty) {
      controller.text = tag;
    } else if (!current.toLowerCase().contains(tag.toLowerCase())) {
      controller.text = '$current • $tag';
    }
    controller.selection = TextSelection.fromPosition(
      TextPosition(offset: controller.text.length),
    );
  }

  void _showApprovalSheet(File imageFile, QualityCheckResult quality) {
    final noteController = TextEditingController();
    int quarterTurns = 0;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (sheetCtx, setModalState) {
            return Padding(
              padding: EdgeInsets.only(
                left: 16,
                right: 16,
                top: 16,
                bottom: MediaQuery.of(sheetCtx).viewInsets.bottom + 20,
              ),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Преглед преди изпращане',
                          style: Theme.of(sheetCtx).textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                        ),
                        IconButton(
                          onPressed: () {
                            setModalState(() {
                              quarterTurns = (quarterTurns + 1) % 4;
                            });
                          },
                          icon: const Icon(Icons.rotate_right),
                          tooltip: 'Завърти',
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Container(
                      height: 220,
                      decoration: BoxDecoration(
                        color: Colors.black12,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: RotatedBox(
                          quarterTurns: quarterTurns,
                          child: Image.file(imageFile, fit: BoxFit.contain),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: quality.isAcceptable
                            ? Colors.green.withValues(alpha: 0.12)
                            : Colors.orange.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            quality.isAcceptable
                                ? Icons.check_circle
                                : Icons.warning_amber_rounded,
                            color: quality.isAcceptable
                                ? Colors.green[800]
                                : Colors.orange[900],
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              quality.feedback,
                              style: const TextStyle(fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: _quickNotes
                          .map(
                            (tag) => ActionChip(
                              label: Text(tag, style: const TextStyle(fontSize: 12)),
                              onPressed: () =>
                                  _appendQuickNote(noteController, tag),
                            ),
                          )
                          .toList(),
                    ),
                    const SizedBox(height: 8),
                    TextField(
                      controller: noteController,
                      decoration: const InputDecoration(
                        labelText: 'Бележка към счетоводителя',
                        hintText: 'По избор...',
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              Navigator.pop(sheetCtx);
                              _captureDocument(ImageSource.camera);
                            },
                            icon: const Icon(Icons.camera_alt_outlined),
                            label: const Text('Снимай пак'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FilledButton.icon(
                            onPressed: () async {
                              final msg = InvoiceMessage(
                                id: DateTime.now()
                                    .millisecondsSinceEpoch
                                    .toString(),
                                imagePath: imageFile.path,
                                note: noteController.text.trim(),
                                createdAt: DateTime.now(),
                                status: DocStatus.pendingUpload,
                                qualityScore: quality.score,
                              );
                              setState(() => _messages.add(msg));
                              await widget.storage.saveMessages(_messages);
                              if (sheetCtx.mounted) Navigator.pop(sheetCtx);
                              await _syncMessage(msg);
                            },
                            icon: const Icon(Icons.send),
                            label: const Text('Изпрати'),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _openFullImage(String path) {
    if (!File(path).existsSync()) return;
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        child: Stack(
          alignment: Alignment.topRight,
          children: [
            InteractiveViewer(
              child: Image.file(File(path), fit: BoxFit.contain),
            ),
            IconButton(
              onPressed: () => Navigator.pop(ctx),
              icon: const Icon(Icons.close, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusBadge(InvoiceMessage msg) {
    switch (msg.status) {
      case DocStatus.pendingUpload:
        return ActionChip(
          avatar: const Icon(Icons.cloud_upload_outlined, size: 15),
          label: const Text('Чака връзка', style: TextStyle(fontSize: 11)),
          onPressed: () => _syncMessage(msg),
          visualDensity: VisualDensity.compact,
        );
      case DocStatus.sent:
        return const Chip(
          label: Text('Изпратена', style: TextStyle(fontSize: 11)),
          visualDensity: VisualDensity.compact,
        );
      case DocStatus.reviewed:
        return Chip(
          label: const Text('Приета', style: TextStyle(fontSize: 11)),
          backgroundColor: Colors.green.withValues(alpha: 0.15),
          visualDensity: VisualDensity.compact,
        );
      case DocStatus.needsRetake:
        return Chip(
          label: const Text('Нов кадър', style: TextStyle(fontSize: 11)),
          backgroundColor: Colors.red.withValues(alpha: 0.15),
          visualDensity: VisualDensity.compact,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.profile.companyName,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            Text(
              'ЕИК ${widget.profile.eik} • Клипа',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: widget.onResetProfile,
            icon: const Icon(Icons.logout),
            tooltip: 'Смени профил',
          ),
        ],
      ),
      body: Column(
        children: [
          if (_isChecking) const LinearProgressIndicator(),
          Expanded(
            child: _messages.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'Снимай фактура или касова бележка и я изпрати директно на счетоводителя си.',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ListView.builder(
                    padding: const EdgeInsets.all(12),
                    itemCount: _messages.length,
                    itemBuilder: (context, index) {
                      final msg = _messages[index];
                      final imgExists = File(msg.imagePath).existsSync();
                      return Align(
                        alignment: Alignment.centerRight,
                        child: Card(
                          margin: const EdgeInsets.only(bottom: 12),
                          child: Container(
                            width: 290,
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (imgExists)
                                  GestureDetector(
                                    onTap: () => _openFullImage(msg.imagePath),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(8),
                                      child: Image.file(
                                        File(msg.imagePath),
                                        height: 165,
                                        width: double.infinity,
                                        fit: BoxFit.cover,
                                      ),
                                    ),
                                  )
                                else
                                  const SizedBox(
                                    height: 90,
                                    child: Center(
                                      child: Text('Снимката не е налична локално'),
                                    ),
                                  ),
                                if (msg.note.isNotEmpty) ...[
                                  const SizedBox(height: 8),
                                  Text(msg.note),
                                ],
                                if (msg.accountantNote != null &&
                                    msg.accountantNote!.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Container(
                                    width: double.infinity,
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(
                                      color: Colors.amber.withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      'Счетоводител: ${msg.accountantNote}',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    _buildStatusBadge(msg),
                                    Text(
                                      '${msg.createdAt.hour.toString().padLeft(2, '0')}:${msg.createdAt.minute.toString().padLeft(2, '0')}',
                                      style: Theme.of(context).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
              child: Row(
                children: [
                  IconButton.filledTonal(
                    onPressed: () => _captureDocument(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined),
                    tooltip: 'Избери снимка',
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () => _captureDocument(ImageSource.camera),
                      style: FilledButton.styleFrom(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                      ),
                      icon: const Icon(Icons.camera_alt),
                      label: const Text('Снимай документ'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
