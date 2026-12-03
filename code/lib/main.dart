import 'package:material_ui/material_ui.dart';

import 'app_services.dart';
import 'screens/home_gate.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final services = AppServices.create();
  await services.auth.restore();
  runApp(ClassLinkApp(services: services));
}

class ClassLinkApp extends StatelessWidget {
  final AppServices services;

  const ClassLinkApp({super.key, required this.services});

  @override
  Widget build(BuildContext context) => AppScope(
    services: services,
    child: MaterialApp(
      title: 'ClassLink',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      home: const HomeGate(),
    ),
  );
}
