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
  String _lastSpokenLabel = '';
  DateTime _lastSpokenTime = DateTime.now();
  bool _isDetecting = false;

  // IMPROVEMENT: Menghapus kelas 'Belakang_Obat' yang sudah tidak relevan.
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
    // Panggil fungsi inisialisasi secara berurutan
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
      // Pastikan _isDetecting di-set ke false setelah selesai, bahkan jika ada error
      if (mounted) {
        setState(() {
          _isDetecting = false;
        });
      }
    });
  }

  void _handleDetectionResults(List<Map<String, dynamic>>? results) {
    if (results == null || results.isEmpty) {
      // IMPROVEMENT: Hentikan suara jika tidak ada objek terdeteksi
      // Ini mencegah TTS terus mengulang nama obat terakhir saat obat sudah tidak ada di frame
      if (_lastSpokenLabel != '') {
        _flutterTts.stop();
        _lastSpokenLabel = '';
      }
      return;
    }

    // Ambil hasil dengan confidence tertinggi
    results.sort((a, b) => (b['confidence'] as double).compareTo(a['confidence'] as double));
    final bestResult = results.first;
    final String label = bestResult['label'] as String;
    final double confidence = bestResult['confidence'] as double;

    // IMPROVEMENT: Tingkatkan ambang batas confidence karena model Anda sekarang lebih baik
    const double confidenceThreshold = 0.75;
    const int cooldownSeconds = 5; // Jeda 5 detik sebelum mengulang nama obat yang sama

    if (confidence > confidenceThreshold &&
        (label != _lastSpokenLabel ||
            DateTime.now().difference(_lastSpokenTime).inSeconds > cooldownSeconds)) {
      _lastSpokenLabel = label;
      _lastSpokenTime = DateTime.now();
      _speakAndVibrate(label);
    }
  }

  Future<void> _speakAndVibrate(String label) async {
    // Hentikan TTS yang sedang berjalan untuk menghindari tumpang tindih
    await _flutterTts.stop();

    final info = _drugInfo[label];
    String textToSpeak = label; // Default jika info tidak ditemukan

    if (info != null) {
      textToSpeak = "Terdeteksi: $label. Fungsi: ${info['fungsi']}. Dosis: ${info['dosis']}";
    }

    // Bergetar dahulu sebagai notifikasi cepat
    if (await Vibration.hasVibrator()) {
      Vibration.vibrate(duration: 250);
    }

    // Kemudian ucapkan informasinya
    await _flutterTts.speak(textToSpeak);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);

    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      // Hentikan kamera saat aplikasi tidak aktif
      _cameraController?.stopImageStream().catchError((e) {
        debugPrint("Error stopping image stream: $e");
      });
      setState(() {
        _isCameraInitialized = false;
      });
    } else if (state == AppLifecycleState.resumed) {
      // Inisialisasi ulang kamera saat aplikasi kembali aktif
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