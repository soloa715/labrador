import 'package:material_ui/material_ui.dart';

import 'spike/controller.dart';
import 'spike/screen.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(LabradorSpikeApp(controller: SpikeController()));
}

class LabradorSpikeApp extends StatelessWidget {
  const LabradorSpikeApp({super.key, required this.controller});
  final SpikeController controller;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Labrador',
      debugShowCheckedModeBanner: false,
      theme: labradorTheme(),
      home: SpikeScreen(controller: controller),
    );
  }
}
