import 'package:material_ui/material_ui.dart';

import '../theme/color_math.dart';
import '../theme/tokens.dart';

/// Kleines Bild eines Themes: Hintergrund, Kopf, zwei Karten und der runde Knopf
/// (Theme-Auswahl in den Optionen, Vorschau im Marktplatz).
class ThemePreview extends StatelessWidget {
  const ThemePreview({super.key, required this.primary, required this.bg, required this.card, required this.edge});
  final Color primary, bg, card, edge;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth, h = box.maxHeight;
        Widget row(double top) => Positioned(
          left: w * 0.12,
          right: w * 0.12,
          top: h * top,
          height: h * 0.15,
          child: Container(
            decoration: BoxDecoration(
              color: card,
              borderRadius: BorderRadius.circular(Sizes.rThemeCard),
              border: Border(left: BorderSide(color: primary, width: 3)),
              boxShadow: context.tok.previewShadow,
            ),
          ),
        );
        return DecoratedBox(
          decoration: BoxDecoration(
            color: bg,
            border: Border.all(color: edge),
            borderRadius: BorderRadius.circular(Sizes.rTheme),
          ),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(-1, -1),
                radius: 1.1,
                colors: [alpha(primary, 0.35), alpha(primary, 0)],
                stops: const [0, 0.7],
              ),
            ),
            child: Stack(
              children: [
                Positioned(
                  left: w * 0.12,
                  top: h * 0.12,
                  width: w * 0.42,
                  height: h * 0.09,
                  child: DecoratedBox(
                    decoration: BoxDecoration(color: primary, borderRadius: BorderRadius.circular(Sizes.rPill)),
                  ),
                ),
                row(0.30),
                row(0.50),
                Positioned(
                  right: w * 0.12,
                  bottom: h * 0.10,
                  width: w * 0.26,
                  height: w * 0.26,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: primary,
                      shape: BoxShape.circle,
                      boxShadow: context.tok.previewFabShadow,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
