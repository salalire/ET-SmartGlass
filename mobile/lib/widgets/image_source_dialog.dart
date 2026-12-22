import 'package:material_ui/material_ui.dart';
import 'package:image_picker/image_picker.dart';

/// Shows a bottom sheet letting the user pick camera or gallery.
/// Returns the chosen [ImageSource], or null if dismissed.
Future<ImageSource?> showImageSourceDialog(BuildContext context) {
  return showModalBottomSheet<ImageSource>(
    context: context,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Choose Image Source',
                style: Theme.of(ctx).textTheme.titleLarge,
              ),
              const SizedBox(height: 16),
              Semantics(
                button: true,
                label: 'Take a photo with the camera',
                child: ListTile(
                  leading: const Icon(Icons.camera_alt, size: 32),
                  title: const Text('Camera', style: TextStyle(fontSize: 18)),
                  onTap: () => Navigator.of(ctx).pop(ImageSource.camera),
                ),
              ),
              Semantics(
                button: true,
                label: 'Choose a photo from the gallery',
                child: ListTile(
                  leading: const Icon(Icons.photo_library, size: 32),
                  title: const Text('Gallery', style: TextStyle(fontSize: 18)),
                  onTap: () => Navigator.of(ctx).pop(ImageSource.gallery),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
