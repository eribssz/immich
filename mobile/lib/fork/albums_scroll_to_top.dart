// Immich Fork: tapping the Albums tab again scrolls the album list to the top,
// like the Photos tab already does.
import 'package:flutter/widgets.dart';

final forkAlbumsScrollToTop = ValueNotifier<int>(0);

void forkScrollToTop(ScrollController controller) {
  if (controller.hasClients) {
    controller.animateTo(0, duration: const Duration(milliseconds: 400), curve: Curves.easeOutCubic).ignore();
  }
}
