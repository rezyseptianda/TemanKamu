import 'dart:isolate';
import 'dart:async';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import 'package:tflite_flutter/tflite_flutter.dart';

class ObjectDetector {
  static const String _modelPath = 'assets/model.tflite';
  static const String _labelPath = 'assets/labels.txt';

  Interpreter? _interpreter;
  List<String>? _labels;
  Isolate? _isolate;
  SendPort? _sendPort;
  final Completer<void> _isolateReady = Completer<void>();

  ObjectDetector() {
    _loadModel();
  }

  Future<void> _loadModel() async {
    try {
      final options = InterpreterOptions();
      final modelData = await rootBundle.load(_modelPath);
      _interpreter = Interpreter.fromBuffer(modelData.buffer.asUint8List(), options: options);
      final labelData = await rootBundle.loadString(_labelPath);
      _labels = labelData.split('\n').map((label) => label.trim()).where((label) => label.isNotEmpty).toList();

      final receivePort = ReceivePort();
      _isolate = await Isolate.spawn(_isolateEntry, receivePort.sendPort);
      _sendPort = await receivePort.first;
      _isolateReady.complete();
    } catch (e) {
      debugPrint("Error loading model: $e");
    }
  }

  Future<List<Map<String, dynamic>>> processImage(CameraImage cameraImage) async {
    await _isolateReady.future;
    if (_interpreter == null || _labels == null) {
      return [];
    }

    final completer = Completer<List<Map<String, dynamic>>>();
    final responsePort = ReceivePort();

    _sendPort?.send({
      'image': cameraImage,
      'interpreterAddress': _interpreter!.address,
      'labels': _labels!,
      'responsePort': responsePort.sendPort,
    });

    responsePort.listen((message) {
      if (message is List<Map<String, dynamic>>) {
        completer.complete(message);
      }
      responsePort.close();
    });

    return completer.future;
  }

  static void _isolateEntry(SendPort sendPort) {
    final receivePort = ReceivePort();
    sendPort.send(receivePort.sendPort);

    receivePort.listen((message) {
      final image = message['image'] as CameraImage;
      final interpreterAddress = message['interpreterAddress'] as int;
      final labels = message['labels'] as List<String>;
      final responsePort = message['responsePort'] as SendPort;

      final interpreter = Interpreter.fromAddress(interpreterAddress);
      final results = _runInference(interpreter, image, labels);
      responsePort.send(results);
    });
  }

  static List<Map<String, dynamic>> _runInference(Interpreter interpreter, CameraImage image, List<String> labels) {
    final inputShape = interpreter.getInputTensor(0).shape;
    final _ = interpreter.getOutputTensor(0).shape;

    final inputHeight = inputShape[1];
    final inputWidth = inputShape[2];

    final imageBytes = _convertCameraImage(image);
    if (imageBytes == null) return [];

    final resizedImage = img.copyResize(imageBytes, width: inputWidth, height: inputHeight);

    final imageMatrix = List.generate(
      inputHeight,
          (y) => List.generate(
        inputWidth,
            (x) {
          final pixel = resizedImage.getPixel(x, y);
          return [pixel.r / 255.0, pixel.g / 255.0, pixel.b / 255.0];
        },
      ),
    );

    final input = [imageMatrix];

    final numClasses = labels.length;
    final _ = 4 + numClasses; // YOLOv11 output is different
    final outputShapeFromModel = interpreter.getOutputTensor(0).shape;
    final output = List.filled(1 * outputShapeFromModel[1] * outputShapeFromModel[2], 0.0).reshape(outputShapeFromModel);

    interpreter.run(input, output);

    return _processOutput(output[0], labels, image.height.toDouble(), image.width.toDouble());
  }

  static img.Image? _convertCameraImage(CameraImage image) {
    if (image.format.group != ImageFormatGroup.yuv420) {
      debugPrint("Image format not supported: ${image.format.group}");
      return null;
    }

    final int width = image.width;
    final int height = image.height;

    final yPlane = image.planes[0].bytes;
    final uPlane = image.planes[1].bytes;
    final vPlane = image.planes[2].bytes;

    final yRowStride = image.planes[0].bytesPerRow;
    final uvRowStride = image.planes[1].bytesPerRow;
    final uvPixelStride = image.planes[1].bytesPerPixel!;

    final out = img.Image(width: width, height: height);

    for (int y = 0; y < height; y++) {
      for (int x = 0; x < width; x++) {
        final int yIndex = y * yRowStride + x;
        final int uvIndex = (y ~/ 2) * uvRowStride + (x ~/ 2) * uvPixelStride;

        final int yValue = yPlane[yIndex];
        final int uValue = uPlane[uvIndex];
        final int vValue = vPlane[uvIndex];

        final int r = (yValue + 1.402 * (vValue - 128)).round().clamp(0, 255);
        final int g = (yValue - 0.344136 * (uValue - 128) - 0.714136 * (vValue - 128)).round().clamp(0, 255);
        final int b = (yValue + 1.772 * (uValue - 128)).round().clamp(0, 255);

        out.setPixelRgba(x, y, r, g, b, 255);
      }
    }
    return img.copyRotate(out, angle: 90);
  }

  static List<Map<String, dynamic>> _processOutput(List<dynamic> output, List<String> labels, double originalImageHeight, double originalImageWidth) {
    final double imageHeight = originalImageWidth;
    final double imageWidth = originalImageHeight;

    final List<Map<String, dynamic>> results = [];
    final int rows = output.length;
    final int columns = output[0].length;

    List<dynamic> transposedOutput = List.generate(columns, (i) => List.generate(rows, (j) => output[j][i]));

    for (var i = 0; i < transposedOutput.length; i++) {
      final box = transposedOutput[i];

      // Find confidence score and class with highest score
      double maxClassScore = 0;
      int maxClassIndex = -1;
      for (int j = 4; j < box.length; j++) {
        if (box[j] > maxClassScore) {
          maxClassScore = box[j];
          maxClassIndex = j - 4;
        }
      }

      if (maxClassScore > 0.5) { // Confidence threshold
        if (maxClassIndex != -1 && maxClassIndex < labels.length) {
          final x = box[0] * imageWidth; // center_x
          final y = box[1] * imageHeight; // center_y
          final w = box[2] * imageWidth;
          final h = box[3] * imageHeight;

          results.add({
            'rect': Rect.fromLTWH(x - w / 2, y - h / 2, w, h),
            'label': labels[maxClassIndex],
            'confidence': maxClassScore,
          });
        }
      }
    }
    return _nonMaxSuppression(results);
  }

  static List<Map<String, dynamic>> _nonMaxSuppression(List<Map<String, dynamic>> boxes, {double iouThreshold = 0.4}) {
    if (boxes.isEmpty) return [];

    boxes.sort((a, b) => b['confidence'].compareTo(a['confidence']));

    List<Map<String, dynamic>> selectedBoxes = [];

    while (boxes.isNotEmpty) {
      var currentBox = boxes.removeAt(0);
      selectedBoxes.add(currentBox);

      boxes.removeWhere((box) {
        return _calculateIoU(currentBox['rect'], box['rect']) > iouThreshold;
      });
    }

    return selectedBoxes;
  }

  static double _calculateIoU(Rect rect1, Rect rect2) {
    final double intersectionLeft = rect1.left > rect2.left ? rect1.left : rect2.left;
    final double intersectionTop = rect1.top > rect2.top ? rect1.top : rect2.top;
    final double intersectionRight = rect1.right < rect2.right ? rect1.right : rect2.right;
    final double intersectionBottom = rect1.bottom < rect2.bottom ? rect1.bottom : rect2.bottom;

    final double intersectionWidth = intersectionRight - intersectionLeft;
    final double intersectionHeight = intersectionBottom - intersectionTop;

    if (intersectionWidth <= 0 || intersectionHeight <= 0) {
      return 0.0;
    }

    final double intersectionArea = intersectionWidth * intersectionHeight;
    final double unionArea = rect1.width * rect1.height + rect2.width * rect2.height - intersectionArea;

    return intersectionArea / unionArea;
  }

  void dispose() {
    _isolate?.kill(priority: Isolate.immediate);
    _interpreter?.close();
  }
}