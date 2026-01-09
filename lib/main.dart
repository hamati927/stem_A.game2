import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:camera/camera.dart';
import 'package:google_mlkit_pose_detection/google_mlkit_pose_detection.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final cameras = await availableCameras();
  runApp(MyApp(cameras: cameras));
}

class MyApp extends StatelessWidget {
  final List<CameraDescription> cameras;

  const MyApp({super.key, required this.cameras});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '下半身トラッキング',
      theme: ThemeData(
        primarySwatch: Colors.blue,
        useMaterial3: true,
      ),
      home: ExerciseTrackerScreen(cameras: cameras),
    );
  }
}

enum ExerciseType {
  squat,
  singleLegRaise,
}

class ExerciseTrackerScreen extends StatefulWidget {
  final List<CameraDescription> cameras;

  const ExerciseTrackerScreen({super.key, required this.cameras});

  @override
  State<ExerciseTrackerScreen> createState() => _ExerciseTrackerScreenState();
}

class _ExerciseTrackerScreenState extends State<ExerciseTrackerScreen> {
  CameraController? _cameraController;
  PoseDetector? _poseDetector;
  bool _isDetecting = false;
  Pose? _currentPose;
  
  // Exercise tracking
  ExerciseType _currentExercise = ExerciseType.squat;
  int _squatCount = 0;
  int _leftLegRaiseCount = 0;
  int _rightLegRaiseCount = 0;
  
  // State tracking for exercise detection
  bool _isSquatDown = false;
  bool _isLeftLegUp = false;
  bool _isRightLegUp = false;
  
  // Thresholds
  static const double squatAngleThreshold = 100.0; // degrees
  static const double legRaiseHeightThreshold = 0.15; // relative to hip

  @override
  void initState() {
    super.initState();
    _initializeCamera();
    _poseDetector = PoseDetector(
      options: PoseDetectorOptions(
        mode: PoseDetectionMode.stream,
        model: PoseDetectionModel.accurate,
      ),
    );
  }

  Future<void> _initializeCamera() async {
    if (widget.cameras.isEmpty) return;
    
    // Prefer back camera
    CameraDescription camera;
    try {
      camera = widget.cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
      );
    } catch (_) {
      camera = widget.cameras.first;
    }
    
    _cameraController = CameraController(
      camera,
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.yuv420,
    );
    
    await _cameraController!.initialize();
    await _cameraController!.startImageStream(_processCameraImage);
    
    if (mounted) setState(() {});
  }

  Future<void> _processCameraImage(CameraImage image) async {
    if (_isDetecting || _poseDetector == null) return;
    _isDetecting = true;

    try {
      final inputImage = _convertCameraImage(image);
      final poses = await _poseDetector!.processImage(inputImage);
      
      if (poses.isNotEmpty && mounted) {
        setState(() {
          _currentPose = poses.first;
        });
        _analyzeExercise(poses.first);
      }
    } catch (e) {
      debugPrint('Error processing image: $e');
    }

    _isDetecting = false;
  }

  InputImage _convertCameraImage(CameraImage image) {
    final bytes = Uint8List.fromList(
      image.planes.fold<List<int>>(
        [],
        (previousValue, plane) => previousValue..addAll(plane.bytes),
      ),
    );

    final rotation = InputImageRotation.rotation0deg;
    
    return InputImage.fromBytes(
      bytes: bytes,
      metadata: InputImageMetadata(
        size: Size(image.width.toDouble(), image.height.toDouble()),
        rotation: rotation,
        format: InputImageFormat.nv21,
        bytesPerRow: image.planes[0].bytesPerRow,
      ),
    );
  }

  void _analyzeExercise(Pose pose) {
    final landmarks = pose.landmarks;
    
    if (_currentExercise == ExerciseType.squat) {
      _detectSquat(landmarks);
    } else {
      _detectSingleLegRaise(landmarks);
    }
  }

  void _detectSquat(Map<PoseLandmarkType, PoseLandmark> landmarks) {
    final leftHip = landmarks[PoseLandmarkType.leftHip];
    final leftKnee = landmarks[PoseLandmarkType.leftKnee];
    final leftAnkle = landmarks[PoseLandmarkType.leftAnkle];
    
    final rightHip = landmarks[PoseLandmarkType.rightHip];
    final rightKnee = landmarks[PoseLandmarkType.rightKnee];
    final rightAnkle = landmarks[PoseLandmarkType.rightAnkle];

    if (leftHip == null || leftKnee == null || leftAnkle == null ||
        rightHip == null || rightKnee == null || rightAnkle == null) {
      return;
    }

    // Calculate knee angles for both legs
    final leftKneeAngle = _calculateAngle(
      Point(leftHip.x, leftHip.y),
      Point(leftKnee.x, leftKnee.y),
      Point(leftAnkle.x, leftAnkle.y),
    );
    
    final rightKneeAngle = _calculateAngle(
      Point(rightHip.x, rightHip.y),
      Point(rightKnee.x, rightKnee.y),
      Point(rightAnkle.x, rightAnkle.y),
    );

    final avgKneeAngle = (leftKneeAngle + rightKneeAngle) / 2;

    // Squat detection logic
    if (avgKneeAngle < squatAngleThreshold && !_isSquatDown) {
      _isSquatDown = true;
    } else if (avgKneeAngle > squatAngleThreshold + 20 && _isSquatDown) {
      _isSquatDown = false;
      setState(() {
        _squatCount++;
      });
    }
  }

  void _detectSingleLegRaise(Map<PoseLandmarkType, PoseLandmark> landmarks) {
    final leftHip = landmarks[PoseLandmarkType.leftHip];
    final leftKnee = landmarks[PoseLandmarkType.leftKnee];
    final rightHip = landmarks[PoseLandmarkType.rightHip];
    final rightKnee = landmarks[PoseLandmarkType.rightKnee];

    if (leftHip == null || leftKnee == null || rightHip == null || rightKnee == null) {
      return;
    }

    final hipMidY = (leftHip.y + rightHip.y) / 2;
    
    // Left leg raise detection
    final leftKneeHeight = hipMidY - leftKnee.y;
    if (leftKneeHeight > legRaiseHeightThreshold && !_isLeftLegUp) {
      _isLeftLegUp = true;
    } else if (leftKneeHeight < legRaiseHeightThreshold * 0.5 && _isLeftLegUp) {
      _isLeftLegUp = false;
      setState(() {
        _leftLegRaiseCount++;
      });
    }

    // Right leg raise detection
    final rightKneeHeight = hipMidY - rightKnee.y;
    if (rightKneeHeight > legRaiseHeightThreshold && !_isRightLegUp) {
      _isRightLegUp = true;
    } else if (rightKneeHeight < legRaiseHeightThreshold * 0.5 && _isRightLegUp) {
      _isRightLegUp = false;
      setState(() {
        _rightLegRaiseCount++;
      });
    }
  }

  double _calculateAngle(Point<double> a, Point<double> b, Point<double> c) {
    final ba = Point(a.x - b.x, a.y - b.y);
    final bc = Point(c.x - b.x, c.y - b.y);
    
    final dot = ba.x * bc.x + ba.y * bc.y;
    final magBA = sqrt(ba.x * ba.x + ba.y * ba.y);
    final magBC = sqrt(bc.x * bc.x + bc.y * bc.y);
    
    final cosAngle = dot / (magBA * magBC);
    final angle = acos(cosAngle.clamp(-1.0, 1.0)) * 180 / pi;
    
    return angle;
  }

  void _resetCounts() {
    setState(() {
      _squatCount = 0;
      _leftLegRaiseCount = 0;
      _rightLegRaiseCount = 0;
      _isSquatDown = false;
      _isLeftLegUp = false;
      _isRightLegUp = false;
    });
  }

  @override
  void dispose() {
    _cameraController?.dispose();
    _poseDetector?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_cameraController == null || !_cameraController!.value.isInitialized) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('下半身トラッキング'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _resetCounts,
            tooltip: 'カウントリセット',
          ),
        ],
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          CameraPreview(_cameraController!),
          CustomPaint(
            painter: LowerBodyPainter(pose: _currentPose),
          ),
          Positioned(
            top: 20,
            left: 16,
            right: 16,
            child: Card(
              color: Colors.black87,
              child: Padding(
                padding: const EdgeInsets.all(16.0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '運動モード: ${_currentExercise == ExerciseType.squat ? "スクワット" : "片足上げ"}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (_currentExercise == ExerciseType.squat)
                      Text(
                        'スクワット回数: $_squatCount',
                        style: const TextStyle(
                          color: Colors.greenAccent,
                          fontSize: 24,
                          fontWeight: FontWeight.bold,
                        ),
                      )
                    else
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '左足上げ: $_leftLegRaiseCount',
                            style: const TextStyle(
                              color: Colors.cyanAccent,
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            '右足上げ: $_rightLegRaiseCount',
                            style: const TextStyle(
                              color: Colors.orangeAccent,
                              fontSize: 20,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () {
          setState(() {
            _currentExercise = _currentExercise == ExerciseType.squat
                ? ExerciseType.singleLegRaise
                : ExerciseType.squat;
            _resetCounts();
          });
        },
        label: Text(
          _currentExercise == ExerciseType.squat
              ? '片足上げモードに切替'
              : 'スクワットモードに切替',
        ),
        icon: const Icon(Icons.swap_horiz),
      ),
    );
  }
}

class LowerBodyPainter extends CustomPainter {
  final Pose? pose;

  LowerBodyPainter({this.pose});

  @override
  void paint(Canvas canvas, Size size) {
    if (pose == null) return;
    
    final landmarks = pose!.landmarks;
    
    final pointPaint = Paint()
      ..color = Colors.yellow
      ..strokeWidth = 8
      ..style = PaintingStyle.fill;
      
    final linePaint = Paint()
      ..color = Colors.cyan
      ..strokeWidth = 4
      ..style = PaintingStyle.stroke;

    void drawPoint(PoseLandmarkType type) {
      final landmark = landmarks[type];
      if (landmark != null) {
        canvas.drawCircle(
          Offset(landmark.x * size.width, landmark.y * size.height),
          6,
          pointPaint,
        );
      }
    }

    void drawLine(PoseLandmarkType a, PoseLandmarkType b) {
      final la = landmarks[a];
      final lb = landmarks[b];
      if (la != null && lb != null) {
        canvas.drawLine(
          Offset(la.x * size.width, la.y * size.height),
          Offset(lb.x * size.width, lb.y * size.height),
          linePaint,
        );
      }
    }

    // Draw lower body landmarks
    drawPoint(PoseLandmarkType.leftHip);
    drawPoint(PoseLandmarkType.rightHip);
    drawPoint(PoseLandmarkType.leftKnee);
    drawPoint(PoseLandmarkType.rightKnee);
    drawPoint(PoseLandmarkType.leftAnkle);
    drawPoint(PoseLandmarkType.rightAnkle);

    // Draw lower body connections
    drawLine(PoseLandmarkType.leftHip, PoseLandmarkType.rightHip);
    drawLine(PoseLandmarkType.leftHip, PoseLandmarkType.leftKnee);
    drawLine(PoseLandmarkType.leftKnee, PoseLandmarkType.leftAnkle);
    drawLine(PoseLandmarkType.rightHip, PoseLandmarkType.rightKnee);
    drawLine(PoseLandmarkType.rightKnee, PoseLandmarkType.rightAnkle);
  }

  @override
  bool shouldRepaint(covariant LowerBodyPainter oldDelegate) {
    return pose != oldDelegate.pose;
  }
}
