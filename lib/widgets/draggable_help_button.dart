import 'package:flutter/material.dart';
import 'package:flutter_application_1/screens/faq_chat_screen.dart';
import 'faq_chat_screen.dart';

class DraggableHelpButton extends StatefulWidget {
  final VoidCallback onTap;

  const DraggableHelpButton({super.key, required this.onTap});

  @override
  State<DraggableHelpButton> createState() => _DraggableHelpButtonState();
}

class _DraggableHelpButtonState extends State<DraggableHelpButton> {
  Offset _offset =
      const Offset(20, 100); // initial position (right side, middle)

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.of(context).size;

    return Positioned(
      left: _offset.dx,
      top: _offset.dy,
      child: Draggable(
        feedback: _buildButton(isDragging: true),
        childWhenDragging: const SizedBox.shrink(),
        child: _buildButton(isDragging: false),
        onDragEnd: (details) {
          setState(() {
            // Clamp to screen bounds (with padding)
            double newX = details.offset.dx.clamp(20.0, screenSize.width - 80);
            double newY =
                details.offset.dy.clamp(80.0, screenSize.height - 180);
            _offset = Offset(newX, newY);
          });
        },
      ),
    );
  }

  Widget _buildButton({required bool isDragging}) {
    return GestureDetector(
      onTap: widget.onTap,
      child: AnimatedOpacity(
        opacity: isDragging ? 0.7 : 1.0,
        duration: const Duration(milliseconds: 200),
        child: FloatingActionButton(
          mini: true,
          backgroundColor: const Color(0xFF1565FF),
          elevation: isDragging ? 12 : 6,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: const Icon(Icons.help_outline, color: Colors.white),
          tooltip: 'FAQ & Help',
          onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(
                  builder: (context) =>
                      const FaqChatScreen())), // Open FAQ chat on tap
        ),
      ),
    );
  }
}
