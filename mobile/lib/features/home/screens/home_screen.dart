import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:go_router/go_router.dart';
import 'package:et_smartglass/core/constants/route_constants.dart';
import 'package:et_smartglass/core/services/api_service.dart';
import 'package:et_smartglass/core/services/integration_interfaces.dart';
import 'package:et_smartglass/features/voice/services/speech_input_service.dart';
import 'package:et_smartglass/models/health_response.dart';

class HomeScreen extends StatefulWidget {
  final ApiService? apiService;
  final VoiceFeedbackPort? voiceFeedback;
  final ManagedVoiceInput? voiceInput;

  const HomeScreen({
    super.key,
    this.apiService,
    this.voiceFeedback,
    this.voiceInput,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  ApiService get _api => widget.apiService ?? ApiService.instance;

  bool _checkingHealth = false;
  HealthResponse? _health;
  String? _healthError;
  bool _listening = false;
  int _voiceGeneration = 0;

  @override
  void dispose() {
    if (_listening) unawaited(widget.voiceInput?.cancel());
    super.dispose();
  }

  Future<void> _listenForCommand() async {
    final input = widget.voiceInput;
    if (input == null) return;
    final attempt = ++_voiceGeneration;
    if (_listening) {
      await input.cancel();
      if (mounted && attempt == _voiceGeneration) {
        setState(() => _listening = false);
      }
      return;
    }
    setState(() => _listening = true);
    try {
      await widget.voiceFeedback?.stop();
      if (!mounted || attempt != _voiceGeneration) return;
      final command = await input.listenForCommand();
      if (!mounted ||
          attempt != _voiceGeneration ||
          command == null ||
          ModalRoute.of(context)?.isCurrent != true) return;
      final route = switch (command) {
        VoiceCommand.describe => RouteConstants.describe,
        VoiceCommand.ask => RouteConstants.ask,
        VoiceCommand.read => RouteConstants.read,
        VoiceCommand.navigate => RouteConstants.navigation,
        VoiceCommand.stop => null,
      };
      if (route == null) {
        await widget.voiceFeedback?.stop();
      } else {
        unawaited(context.push<void>(route));
      }
    } on VoiceInputException catch (error) {
      if (mounted &&
          attempt == _voiceGeneration &&
          ModalRoute.of(context)?.isCurrent == true) {
        if (!MediaQuery.accessibleNavigationOf(context)) {
          unawaited(widget.voiceFeedback?.speak(error.message));
        }
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(error.message)));
      }
    } finally {
      if (mounted && attempt == _voiceGeneration) {
        setState(() => _listening = false);
      }
    }
  }

  Future<void> _checkBackendHealth() async {
    if (_checkingHealth) return;
    setState(() { _checkingHealth = true; _healthError = null; });
    final result = await _api.checkHealth();
    if (!mounted) return;
    setState(() {
      _checkingHealth = false;
      if (result.isSuccess) {
        _health = result.data;
        _healthError = null;
      } else {
        _health = null;
        _healthError = result.error ?? 'Backend unavailable.';
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    return Scaffold(
      body: SafeArea(
        child: CustomScrollView(
          slivers: [
            // ── App Bar ──────────────────────────────────────────────
            SliverAppBar(
              expandedHeight: 140,
              floating: false,
              pinned: true,
              backgroundColor: colors.surface,
              flexibleSpace: FlexibleSpaceBar(
                titlePadding: const EdgeInsets.only(left: 20, bottom: 16),
                title: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: colors.primary.withValues(alpha: 0.2),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.remove_red_eye,
                          color: colors.primary, size: 20),
                    ),
                    const SizedBox(width: 10),
                    Text('ET-SmartGlass',
                        style: theme.textTheme.titleLarge?.copyWith(
                          color: colors.onSurface,
                          fontWeight: FontWeight.bold,
                        )),
                  ],
                ),
                background: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        colors.primary.withValues(alpha: 0.3),
                        colors.surface,
                      ],
                    ),
                  ),
                  child: Align(
                    alignment: Alignment.topRight,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8, right: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (widget.voiceFeedback != null)
                            IconButton(
                              icon: const Icon(Icons.stop),
                              tooltip: 'Stop speech',
                              onPressed: widget.voiceFeedback!.stop,
                            ),
                          IconButton(
                            icon: const Icon(Icons.bluetooth),
                            tooltip: 'Device Status',
                            onPressed: () =>
                                context.push(RouteConstants.bluetooth),
                          ),
                          IconButton(
                            icon: const Icon(Icons.settings),
                            tooltip: 'Settings',
                            onPressed: () =>
                                context.push(RouteConstants.settings),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // ── Body ─────────────────────────────────────────────────
            SliverPadding(
              padding: const EdgeInsets.all(16),
              sliver: SliverList(
                delegate: SliverChildListDelegate([
                  // Greeting
                  Text(
                    'What would you like to do?',
                    style: theme.textTheme.headlineMedium,
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 16),

                  // Backend status card
                  _BackendStatusCard(
                    checking: _checkingHealth,
                    health: _health,
                    error: _healthError,
                    onCheck: _checkBackendHealth,
                  ),
                  const SizedBox(height: 20),

                  // Voice command button
                  if (widget.voiceInput != null) ...[
                    _VoiceCommandButton(
                      listening: _listening,
                      onTap: _listenForCommand,
                    ),
                    const SizedBox(height: 20),
                  ],

                  // Feature grid
                  Text(
                    'Features',
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: colors.onSurface.withValues(alpha: 0.7),
                    ),
                  ),
                  const SizedBox(height: 12),
                  GridView.count(
                    crossAxisCount: 2,
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    crossAxisSpacing: 12,
                    mainAxisSpacing: 12,
                    childAspectRatio: 1.1,
                    children: [
                      _FeatureCard(
                        icon: Icons.visibility,
                        label: 'Describe',
                        hint: 'Describe your surroundings using AI',
                        color: const Color(0xFF1565C0),
                        onTap: () => context.push(RouteConstants.describe),
                      ),
                      _FeatureCard(
                        icon: Icons.question_answer,
                        label: 'Ask',
                        hint: 'Ask a question about what the camera sees',
                        color: const Color(0xFF00897B),
                        onTap: () => context.push(RouteConstants.ask),
                      ),
                      _FeatureCard(
                        icon: Icons.text_fields,
                        label: 'Read',
                        hint: 'Read text from signs, labels, or documents',
                        color: const Color(0xFF6A1B9A),
                        onTap: () => context.push(RouteConstants.read),
                      ),
                      _FeatureCard(
                        icon: Icons.navigation,
                        label: 'Navigate',
                        hint: 'Get walking directions to a destination',
                        color: const Color(0xFFE65100),
                        onTap: () => context.push(RouteConstants.navigation),
                      ),
                      _FeatureCard(
                        icon: Icons.camera_alt,
                        label: 'Camera',
                        hint: 'View or capture an image from the glasses',
                        color: const Color(0xFF00695C),
                        onTap: () => context.push(RouteConstants.camera),
                      ),
                    ],
                  ),
                  const SizedBox(height: 24),
                ]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Voice command button ──────────────────────────────────────────────────────

class _VoiceCommandButton extends StatelessWidget {
  final bool listening;
  final VoidCallback onTap;

  const _VoiceCommandButton({required this.listening, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: listening ? 'Cancel voice command' : 'Start voice command',
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          padding: const EdgeInsets.symmetric(vertical: 16),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: listening
                  ? [colors.error, colors.error.withValues(alpha: 0.7)]
                  : [colors.primary, colors.primary.withValues(alpha: 0.7)],
            ),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: (listening ? colors.error : colors.primary)
                    .withValues(alpha: 0.3),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                listening ? Icons.mic_off : Icons.mic,
                color: Colors.white,
                size: 28,
              ),
              const SizedBox(width: 12),
              Text(
                listening ? 'Listening… tap to cancel' : 'Voice Command',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Feature card ─────────────────────────────────────────────────────────────

class _FeatureCard extends StatelessWidget {
  final IconData icon;
  final String label;
  final String hint;
  final Color color;
  final VoidCallback onTap;

  const _FeatureCard({
    required this.icon,
    required this.label,
    required this.hint,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      button: true,
      label: label,
      hint: hint,
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                color.withValues(alpha: 0.85),
                color.withValues(alpha: 0.5),
              ],
            ),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: 0.3),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Icon(icon, color: Colors.white, size: 32),
                ),
                const SizedBox(height: 12),
                Text(
                  label,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Backend status card ───────────────────────────────────────────────────────

class _BackendStatusCard extends StatelessWidget {
  final bool checking;
  final HealthResponse? health;
  final String? error;
  final VoidCallback onCheck;

  const _BackendStatusCard({
    required this.checking,
    required this.health,
    required this.error,
    required this.onCheck,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;

    final String statusText;
    final IconData statusIcon;
    final Color statusColor;

    if (checking) {
      statusText = 'Checking backend connection...';
      statusIcon = Icons.sync;
      statusColor = colors.primary;
    } else if (health != null && health!.isHealthy) {
      statusText = 'Connected: ${health!.application} (v${health!.version})';
      statusIcon = Icons.cloud_done;
      statusColor = colors.secondary;
    } else if (error != null) {
      statusText = error!;
      statusIcon = Icons.cloud_off;
      statusColor = colors.error;
    } else {
      statusText = 'Tap to check backend connection';
      statusIcon = Icons.cloud_queue;
      statusColor = colors.onSurface.withValues(alpha: 0.6);
    }

    return Semantics(
      liveRegion: true,
      label: 'Backend status: $statusText',
      child: Card(
        margin: EdgeInsets.zero,
        child: InkWell(
          onTap: checking ? null : onCheck,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: checking
                      ? SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: statusColor,
                          ),
                        )
                      : Icon(statusIcon, color: statusColor, size: 24),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Backend Status',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: colors.onSurface.withValues(alpha: 0.6),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        statusText,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: statusColor,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.chevron_right,
                  color: colors.onSurface.withValues(alpha: 0.4),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
