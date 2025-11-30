import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:temankamu/bounding_box_painter.dart';
import 'package:temankamu/object_detector.dart';
import 'package:vibration/vibration.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  CameraController? _cameraController;
  bool _isCameraInitialized = false;
  late final ObjectDetector _objectDetector;
  List<Map<String, dynamic>>? _detectionResults;
  final FlutterTts _flutterTts = FlutterTts();

  // Mengganti _lastSpokenLabel dengan List/Set untuk melacak grup obat terakhir
  Set<String> _lastSpokenLabels = {};
  DateTime _lastSpokenTime = DateTime.now();
  bool _isDetecting = false;

  final Map<String, Map<String, String>> _drugInfo = {
    'Cotrimoxazole': {
      'fungsi': 'Antibiotik untuk mengobati berbagai jenis infeksi bakteri.',
      'dosis': 'Dosis harus sesuai dengan resep dokter.'
    },
    'Diatabs': {
      'fungsi': 'Untuk pengobatan simtomatik pada diare non-spesifik.',
      'dosis': 'Dewasa: 2 tablet setelah buang air besar pertama, maksimal 12 tablet per hari.'
    },
    'Neozep': {
      'fungsi': 'Meredakan gejala flu seperti demam, sakit kepala, dan hidung tersumbat.',
      'dosis': 'Dewasa: 1 tablet, 3 sampai 4 kali sehari.'
    },
    'Oralit': {
      'fungsi': 'Menggantikan cairan dan elektrolit tubuh yang hilang akibat diare atau muntah.',
      'dosis': 'Larutkan satu sachet dalam 200 mililiter air matang.'
    },
    'Panadol': {
      'fungsi': 'Meredakan sakit kepala, nyeri seperti sakit gigi, dan menurunkan demam.',
      'dosis': 'Dewasa: 1 sampai 2 tablet, 3 sampai 4 kali sehari.'
    },
    'Paracetamol': {
      'fungsi': 'Menurunkan demam dan meredakan nyeri ringan hingga sedang.',
      'dosis': 'Dewasa: 1 sampai 2 tablet, 3 sampai 4 kali sehari.'
    },
  };

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _objectDetector = ObjectDetector();
    _initialize();
  }

  Future<void> _initialize() async {
    await _initializeTts();
    await _initializeCamera();
  }

  Future<void> _initializeTts() async {
    await _flutterTts.setLanguage("id-ID");
    await _flutterTts.setSpeechRate(0.5);
    await _flutterTts.setPitch(1.0);
    // PERBAIKAN 1: Menggunakan awaitSpeakCompletion alih-alih setAwaitOptions
    await _flutterTts.awaitSpeakCompletion(true);
    debugPrint("TTS Initialized");
  }

  Future<void> _initializeCamera() async {
    final cameras = await availableCameras();
    if (cameras.isEmpty) {
      debugPrint("Tidak ada kamera yang tersedia.");
      return;
    }
    _cameraController = CameraController(
      cameras.first,
      ResolutionPreset.high,
      enableAudio: false,
    );
    try {
      await _cameraController!.initialize();
      await _cameraController!.startImageStream(_processCameraImage);
      if (mounted) {
        setState(() {
          _isCameraInitialized = true;
        });
        debugPrint("Camera Initialized and stream started");
      }
    } catch (e) {
      debugPrint("Error initializing camera: $e");
    }
  }

  void _processCameraImage(CameraImage image) {
    if (_isDetecting || !mounted) return;

    setState(() {
      _isDetecting = true;
    });

    _objectDetector.processImage(image).then((results) {
      if (mounted) {
        setState(() {
          _detectionResults = results;
        });
        _handleDetectionResults(results);
      }
    }).whenComplete(() {
      if (mounted) {
        setState(() {
          _isDetecting = false;
        });
      }
    });
  }

  void _handleDetectionResults(List<Map<String, dynamic>>? results) {
    if (results == null || results.isEmpty) {
      if (_lastSpokenLabels.isNotEmpty) {
        // Jangan stop TTS paksa agar informasi obat terakhir selesai dibacakan
        // Tapi kita reset state agar jika obat muncul lagi, bisa dibaca ulang
        _lastSpokenLabels.clear();
      }
      return;
    }

    const double confidenceThreshold = 0.75;
    const int cooldownSeconds = 8;

    // 1. Filter hasil berdasarkan confidence
    final highConfidenceResults = results
        .where((r) => (r['confidence'] as double) > confidenceThreshold)
        .toList();

    if (highConfidenceResults.isEmpty) return;

    // 2. Ambil nama label yang unik (menggunakan Set)
    final Set<String> currentLabels = highConfidenceResults
        .map((r) => r['label'] as String)
        .toSet();

    // PERBAIKAN 2: Memperbaiki logika cascade operator (..)
    // Kita buat list dulu, sort, baru join secara terpisah agar tipe datanya benar (String)
    final List<String> sortedLabels = currentLabels.toList()..sort();
    final String currentLabelsString = sortedLabels.join(',');

    // Lakukan hal yang sama untuk label sebelumnya untuk perbandingan
    final List<String> sortedLastLabels = _lastSpokenLabels.toList()..sort();
    final String lastLabelsString = sortedLastLabels.join(',');

    if (currentLabelsString != lastLabelsString ||
        DateTime.now().difference(_lastSpokenTime).inSeconds > cooldownSeconds) {

      _lastSpokenLabels = currentLabels;
      _lastSpokenTime = DateTime.now();
      _speakAndVibrateMulti(sortedLabels);
    }
  }

  Future<void> _speakAndVibrateMulti(List<String> labels) async {
    // Stop suara sebelumnya agar tidak tumpang tindih
    await _flutterTts.stop();

    // 1. Bangun Kalimat Lengkap
    StringBuffer speechBuffer = StringBuffer();

    // Header kalimat
    if (labels.length == 1) {
      speechBuffer.write("Terdeteksi: ${labels.first}. ");
    } else {
      String namesList = labels.join(', ');
      speechBuffer.write("Terdeteksi ${labels.length} obat: $namesList. ");
    }

    // Body kalimat (Detail masing-masing obat)
    for (String label in labels) {
      final info = _drugInfo[label];
      if (info != null) {
        speechBuffer.write("Untuk $label: Fungsi: ${info['fungsi']}. Dosis: ${info['dosis']}. ");
      }
    }

    String finalSpeech = speechBuffer.toString();

    // 2. Eksekusi Getar
    if (await Vibration.hasVibrator()) {
      Vibration.vibrate(duration: 250);
    }

    // 3. Eksekusi Suara
    await _flutterTts.speak(finalSpeech);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);

    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _cameraController?.stopImageStream().catchError((e) {
        debugPrint("Error stopping image stream: $e");
      });
      setState(() {
        _isCameraInitialized = false;
      });
    } else if (state == AppLifecycleState.resumed) {
      if (_cameraController == null || !_cameraController!.value.isInitialized) {
        _initializeCamera();
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cameraController?.dispose();
    _objectDetector.dispose();
    _flutterTts.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isCameraInitialized || _cameraController == null) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 20),
                Text("Mempersiapkan kamera...", style: TextStyle(color: Colors.white)),
              ],
            )),
      );
    }

    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          CameraPreview(_cameraController!),
          if (_detectionResults != null)
            CustomPaint(
              painter: BoundingBoxPainter(
                results: _detectionResults!,
                previewSize: _cameraController!.value.previewSize!,
                screenSize: MediaQuery.of(context).size,
              ),
            ),
        ],
      ),
    );
  }
}