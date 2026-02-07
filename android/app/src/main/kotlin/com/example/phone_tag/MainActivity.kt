package com.example.phone_tag

import android.content.pm.PackageManager
import android.os.Handler
import android.os.Looper
import android.util.Log
import androidx.camera.core.*
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {

    private val CHANNEL = "phone_tag/light"
    private val cameraExecutor = Executors.newSingleThreadExecutor()

    private var camera: Camera? = null

    // Fairness & safety
    private var hitCooldown = false
    private var hitCooldownTime = 2000L
    private var ignoreHitsUntil = 0L

    // Brightness tracking
    private var ambientBrightness = 0

    // Flash pattern state
    private var flashState = 0
    private var lastFlashTime = 0L

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        if (ActivityCompat.checkSelfPermission(
                this,
                android.Manifest.permission.CAMERA
            ) == PackageManager.PERMISSION_GRANTED
        ) {
            startCamera()
        } else {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(android.Manifest.permission.CAMERA),
                101
            )
        }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "shoot" -> {
                        fireFlashOnce()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)

        if (requestCode == 101 &&
            grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        ) {
            Log.d("PhoneTag", "CAMERA PERMISSION GRANTED")
            startCamera()
        } else {
            Log.e("PhoneTag", "CAMERA PERMISSION DENIED")
        }
    }

    // ================= CAMERA SETUP =================

    private fun startCamera() {
        val cameraProviderFuture = ProcessCameraProvider.getInstance(this)

        cameraProviderFuture.addListener({
            val cameraProvider = cameraProviderFuture.get()

            val analysis = ImageAnalysis.Builder()
                .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                .build()

            analysis.setAnalyzer(cameraExecutor) { image ->
                detectFlash(image)
                image.close()
            }

            val cameraSelector = CameraSelector.Builder()
                .requireLensFacing(CameraSelector.LENS_FACING_BACK)
                .build()

            try {
                cameraProvider.unbindAll()
                camera = cameraProvider.bindToLifecycle(
                    this,
                    cameraSelector,
                    analysis
                )
                Log.d("PhoneTag", "Camera started (BACK)")
            } catch (e: Exception) {
                Log.e("PhoneTag", "Camera bind failed", e)
            }
        }, ContextCompat.getMainExecutor(this))
    }

    // ================= FLASH (CameraX Torch) =================

    private fun fireFlashOnce() {
        val cam = camera ?: return
        val handler = Handler(Looper.getMainLooper())

        // Ignore own flash reflections
        ignoreHitsUntil = System.currentTimeMillis() + 800

        try {
            cam.cameraControl.enableTorch(true)
            Log.d("PhoneTag", "FLASH ON 1")

            handler.postDelayed({
                cam.cameraControl.enableTorch(false)
                Log.d("PhoneTag", "FLASH OFF 1")
            }, 250)

            handler.postDelayed({
                cam.cameraControl.enableTorch(true)
                Log.d("PhoneTag", "FLASH ON 2")
            }, 400)

            handler.postDelayed({
                cam.cameraControl.enableTorch(false)
                Log.d("PhoneTag", "FLASH OFF 2")
            }, 650)

        } catch (e: Exception) {
            Log.e("PhoneTag", "CameraX torch error", e)
        }
    }

    // ================= HIT DETECTION =================

    private fun detectFlash(image: ImageProxy) {
        val now = System.currentTimeMillis()

        if (hitCooldown || now < ignoreHitsUntil) return

        val buffer = image.planes[0].buffer
        val data = ByteArray(buffer.remaining())
        buffer.get(data)

        var sum = 0
        for (b in data) {
            sum += (b.toInt() and 0xFF)
        }

        val brightness = sum / data.size
        Log.d("PhoneTag", "Brightness=$brightness")

        // Rolling ambient baseline
        ambientBrightness = (ambientBrightness * 9 + brightness) / 10

        when (flashState) {
            0 -> {
                // First spike
                if (brightness > ambientBrightness + 20) {
                    flashState = 1
                    lastFlashTime = now
                    Log.d("PhoneTag", "Flash pattern step 1")
                }
            }

            1 -> {
                // Drop
                if (brightness < ambientBrightness + 10) {
                    flashState = 2
                    lastFlashTime = now
                    Log.d("PhoneTag", "Flash pattern step 2")
                } else if (now - lastFlashTime > 300) {
                    flashState = 0
                }
            }

            2 -> {
                // Second spike confirms hit
                if (brightness > ambientBrightness + 20) {
                    Log.d("PhoneTag", "FLASH HIT detected")

                    hitCooldown = true
                    flashState = 0

                    Handler(Looper.getMainLooper()).post {
                        MethodChannel(
                            flutterEngine!!.dartExecutor.binaryMessenger,
                            CHANNEL
                        ).invokeMethod("onHit", null)
                    }

                    Handler(Looper.getMainLooper()).postDelayed({
                        hitCooldown = false
                    }, hitCooldownTime)
                } else if (now - lastFlashTime > 300) {
                    flashState = 0
                }
            }
        }
    }
}
