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

  // --- BAGIAN INI DIMODIFIKASI UNTUK SUARA LEBIH NATURAL ---
  Future<void> _initializeTts() async {
    // 1. Paksa menggunakan Google TTS Engine (biasanya kualitasnya lebih baik)
    await _flutterTts.setEngine("com.google.android.tts");

    // 2. Set Bahasa
    await _flutterTts.setLanguage("id-ID");

    // 3. Atur Kecepatan & Nada agar tidak terlalu "Robot"
    // 0.5 adalah default. 0.4 biasanya terdengar lebih tenang dan jelas.
    await _flutterTts.setSpeechRate(0.4);
    // 1.0 adalah normal. Turunkan sedikit ke 0.9 agar suara lebih berat/bulat (opsional)
    await _flutterTts.setPitch(1.0);

    // 4. Cari variasi suara terbaik (Opsional, mencoba mencari suara selain default)
    try {
      final voices = await _flutterTts.getVoices;
      // Filter suara yang memiliki kode 'id-ID' (Bahasa Indonesia)
      final indonesianVoices = List<Map>.from(voices).where((voice) {
        return voice['locale'].toString().contains('id-ID');
      }).toList();

      if (indonesianVoices.isNotEmpty) {
        // Log daftar suara yang ditemukan (bisa dilihat di Run tab)
        for (var v in indonesianVoices) {
          debugPrint("Suara ditemukan: ${v['name']}");
        }

        // Kita coba pilih suara yang mengandung kata "network" (biasanya kualitas tinggi online)
        // atau pilih varian selain yang default jika ada.
        // Jika tidak ketemu yang spesifik, dia akan tetap pakai default id-ID.
        var bestVoice = indonesianVoices.firstWhere(
              (v) => v['name'].toString().contains('network'),
          orElse: () => indonesianVoices.last, // Ambil yang terakhir biasanya varian berbeda
        );

        await _flutterTts.setVoice({"name": bestVoice['name'], "locale": bestVoice['locale']});
        debugPrint("Menggunakan suara: ${bestVoice['name']}");
      }
    } catch (e) {
      debugPrint("Gagal mengatur variasi suara khusus: $e");
    }

    // 5. Tunggu sampai bicara selesai
    await _flutterTts.awaitSpeakCompletion(true);
    debugPrint("TTS Initialized with Enhanced Voice Settings");
  }
  // ---------------------------------------------------------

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

    // Sort dan join
    final List<String> sortedLabels = currentLabels.toList()..sort();
    final String currentLabelsString = sortedLabels.join(',');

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
    await _flutterTts.stop();

    StringBuffer speechBuffer = StringBuffer();

    if (labels.length == 1) {
      speechBuffer.write("Terdeteksi: ${labels.first}. ");
    } else {
      String namesList = labels.join(', ');
      speechBuffer.write("Terdeteksi ${labels.length} obat: $namesList. ");
    }

    for (String label in labels) {
      final info = _drugInfo[label];
      if (info != null) {
        speechBuffer.write("Untuk $label: Fungsi: ${info['fungsi']}. Dosis: ${info['dosis']}. ");
      }
    }

    String finalSpeech = speechBuffer.toString();

    if (await Vibration.hasVibrator()) {
      Vibration.vibrate(duration: 250);
    }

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