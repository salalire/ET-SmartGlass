import 'package:material_ui/material_ui.dart';
import 'package:et_smartglass/features/navigation/services/walking_navigation_controller.dart';
import 'package:et_smartglass/features/navigation/services/walking_navigation_ports.dart';

class NavigationScreen extends StatefulWidget {
  final WalkingNavigationController Function()? createController;

  const NavigationScreen({super.key, this.createController});

  @override
  State<NavigationScreen> createState() => _NavigationScreenState();
}

class _NavigationScreenState extends State<NavigationScreen> {
  final _latitude = TextEditingController();
  final _longitude = TextEditingController();
  late final _navigation = widget.createController?.call();
  String? _coordinateError;

  @override
  void dispose() {
    _navigation?.dispose();
    _latitude.dispose();
    _longitude.dispose();
    super.dispose();
  }

  Future<void> _start() async {
    final latitude = double.tryParse(_latitude.text.trim());
    final longitude = double.tryParse(_longitude.text.trim());
    GeoPoint destination;
    try {
      if (latitude == null || longitude == null) throw ArgumentError();
      destination = GeoPoint(latitude, longitude);
    } on ArgumentError {
      setState(
        () => _coordinateError =
            'Enter latitude from −90 to 90 and longitude from −180 to 180.',
      );
      return;
    }

    setState(() => _coordinateError = null);
    await _navigation?.start(destination);
  }

  @override
  Widget build(BuildContext context) {
    final navigation = _navigation;
    return Scaffold(
      appBar: AppBar(title: const Text('Navigate')),
      body: SafeArea(
        child: navigation == null
            ? const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Set a pedestrian routing service to start walking guidance.',
                ),
              )
            : ListenableBuilder(
                listenable: navigation,
                builder: (context, _) {
                  final busy =
                      navigation.status == WalkingStatus.acquiring ||
                      navigation.status == WalkingStatus.routing;
                  return ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      TextField(
                        controller: _latitude,
                        decoration: const InputDecoration(
                          labelText: 'Destination latitude',
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                      ),
                      TextField(
                        controller: _longitude,
                        decoration: const InputDecoration(
                          labelText: 'Destination longitude',
                        ),
                        keyboardType: const TextInputType.numberWithOptions(
                          decimal: true,
                          signed: true,
                        ),
                      ),
                      const SizedBox(height: 16),
                      ElevatedButton(
                        onPressed: busy ? null : _start,
                        child: const Text('Start walking guidance'),
                      ),
                      if (navigation.status != WalkingStatus.idle)
                        OutlinedButton(
                          onPressed: navigation.stop,
                          child: const Text('Stop guidance'),
                        ),
                      const SizedBox(height: 16),
                      Semantics(
                        liveRegion: true,
                        child: Text(_coordinateError ?? navigation.message),
                      ),
                      if (navigation.instruction case final instruction?)
                        Text(
                          instruction,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                    ],
                  );
                },
              ),
      ),
    );
  }
}
