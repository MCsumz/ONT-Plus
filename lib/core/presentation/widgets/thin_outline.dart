import 'package:flutter/material.dart';

/// [Border.all] for round corners, drawn as a line. A plain border is filled
/// as the ring between two outlines, which on a tall card costs the graphics
/// chip as much as the card's whole area, on every frame scrolled.
class ThinOutline extends Border {
  ThinOutline(Color color, double width)
    : super.fromBorderSide(BorderSide(color: color, width: width));

  @override
  void paint(
    Canvas canvas,
    Rect rect, {
    TextDirection? textDirection,
    BoxShape shape = BoxShape.rectangle,
    BorderRadius? borderRadius,
  }) {
    if (shape != BoxShape.rectangle || borderRadius == null) {
      super.paint(
        canvas,
        rect,
        textDirection: textDirection,
        shape: shape,
        borderRadius: borderRadius,
      );
      return;
    }
    canvas.drawRRect(
      borderRadius.toRRect(rect).deflate(top.width / 2),
      Paint()
        ..color = top.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = top.width,
    );
  }
}
