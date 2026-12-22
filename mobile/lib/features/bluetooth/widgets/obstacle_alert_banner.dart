import 'package:material_ui/material_ui.dart';
import 'package:et_smartglass/models/obstacle_telemetry.dart';

/// Accessible banner displaying the current obstacle alert state and
/// exposing live-region semantics for Android TalkBack.
class ObstacleAlertBanner extends StatelessWidget {
  final ObstacleAlertState state;

  const ObstacleAlertBanner({super.key, required this.state});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final visual = _visualForState(state, colors);
    final distance = state.latestValidReading?.distanceMeters;

    return Semantics(
      liveRegion: true,
      excludeSemantics: true,
      label: state.semanticAnnouncement,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: visual.accentColor.withValues(alpha: 0.14),
          border: Border.all(color: visual.accentColor, width: 2),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (state.isSimulatedSource) ...[
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: colors.surface,
                  border: Border.all(
                    color: colors.onSurface.withValues(alpha: 0.4),
                  ),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Simulated telemetry (hardware unverified)',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 12),
            ],
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(visual.icon, color: visual.accentColor, size: 32),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        visual.heading,
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: visual.accentColor,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        state.summaryMessage,
                        style: theme.textTheme.bodyLarge,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (state.status != ObstacleAlertStatus.clear &&
                distance != null &&
                distance.isFinite &&
                distance >= 0) ...[
              const SizedBox(height: 12),
              Text(
                'Measured distance: ${distance.toStringAsFixed(1)} m',
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  _BannerVisual _visualForState(
    ObstacleAlertState current,
    ColorScheme colors,
  ) {
    switch (current.status) {
      case ObstacleAlertStatus.danger:
        return _BannerVisual(
          heading: 'Danger',
          icon: Icons.warning_amber_rounded,
          accentColor: colors.error,
        );
      case ObstacleAlertStatus.caution:
        return _BannerVisual(
          heading: 'Caution',
          icon: Icons.report_problem_outlined,
          accentColor: colors.primary,
        );
      case ObstacleAlertStatus.clear:
        return _BannerVisual(
          heading: 'No proximity warning',
          icon: Icons.sensors,
          accentColor: colors.secondary,
        );
      case ObstacleAlertStatus.unknown:
        final heading = switch (current.unknownReason) {
          ObstacleUnknownReason.awaitingReading => 'Awaiting Sensor Reading',
          ObstacleUnknownReason.staleReading => 'Reading Expired (Unknown)',
          ObstacleUnknownReason.invalidReading => 'Invalid Reading (Unknown)',
          ObstacleUnknownReason.readingsUnavailable => 'Telemetry Unavailable',
          null => 'Status Unknown',
        };
        return _BannerVisual(
          heading: heading,
          icon: Icons.help_outline,
          accentColor: colors.primary,
        );
      case ObstacleAlertStatus.disconnected:
        return _BannerVisual(
          heading: 'Disconnected',
          icon: Icons.bluetooth_disabled,
          accentColor: colors.onSurface.withValues(alpha: 0.75),
        );
    }
  }
}

class _BannerVisual {
  final String heading;
  final IconData icon;
  final Color accentColor;

  const _BannerVisual({
    required this.heading,
    required this.icon,
    required this.accentColor,
  });
}
