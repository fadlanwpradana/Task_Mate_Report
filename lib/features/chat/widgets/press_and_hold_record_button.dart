import 'package:flutter/material.dart';

import '../../../core/theme/app_theme.dart';

class PressAndHoldRecordButton extends StatefulWidget {
  const PressAndHoldRecordButton({
    required this.label,
    required this.isRecording,
    required this.isEnabled,
    required this.onStart,
    required this.onRelease,
    required this.onCancel,
    super.key,
  });

  final String label;
  final bool isRecording;
  final bool isEnabled;
  final VoidCallback onStart;
  final VoidCallback onRelease;
  final VoidCallback onCancel;

  @override
  State<PressAndHoldRecordButton> createState() =>
      _PressAndHoldRecordButtonState();
}

class _PressAndHoldRecordButtonState extends State<PressAndHoldRecordButton> {
  var _isPressed = false;

  void _handlePointerDown(PointerDownEvent event) {
    if (!widget.isEnabled) return;
    _isPressed = true;
    widget.onStart();
  }

  void _handlePointerUp(PointerEvent event) {
    if (!_isPressed) return;
    _isPressed = false;
    widget.onRelease();
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    if (!_isPressed) return;
    _isPressed = false;
    widget.onCancel();
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: _handlePointerDown,
      onPointerUp: _handlePointerUp,
      onPointerCancel: _handlePointerCancel,
      child: Semantics(
        label: widget.label,
        button: true,
        child: Tooltip(
          message: widget.label,
          child: Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: widget.isRecording
                  ? Colors.red.withValues(alpha: 0.12)
                  : AppColors.background,
              shape: BoxShape.circle,
              border: Border.all(
                color: widget.isRecording ? Colors.red : AppColors.border,
              ),
            ),
            child: Icon(
              Icons.mic_rounded,
              size: 20,
              color: widget.isRecording ? Colors.red : AppColors.brand,
            ),
          ),
        ),
      ),
    );
  }
}
