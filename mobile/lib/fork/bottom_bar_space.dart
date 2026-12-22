// Immich Fork: the floating bottom bar sits over the page, so scrolling
// pages need room at the end to scroll their last item above it.
// MediaQuery's bottom padding already holds the bar plus the system bar.
import 'package:flutter/material.dart';

class ForkBottomBarSpace extends StatelessWidget {
  const ForkBottomBarSpace({super.key});

  @override
  Widget build(BuildContext context) =>
      SliverToBoxAdapter(child: SizedBox(height: MediaQuery.paddingOf(context).bottom));
}
