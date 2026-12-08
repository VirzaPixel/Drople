import 'package:flutter/material.dart';

import '../l10n/l10n.dart';
import '../services/device_profile.dart';
import '../services/drople_network.dart';
import '../theme/app_theme.dart';
import '../widgets/ui.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final TextEditingController _nameController = TextEditingController();
  String _systemName = '';
  bool _saving = false;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    await DeviceProfile.instance.load();
    final system = await DropleNetwork.shared.systemDeviceName();
    if (!mounted) return;
    setState(() {
      _systemName = system;
      _nameController.text = DeviceProfile.instance.customName ?? '';
      _ready = true;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final custom = _nameController.text.trim();
    try {
      await DeviceProfile.instance.save(
        customName: custom.isEmpty ? null : custom,
      );
      await DropleNetwork.shared.applyAdvertisedName(
        customName: DeviceProfile.instance.customName,
      );
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            custom.isEmpty
                ? context.l10n.t('profile.useSystem')
                : context.l10n.t('profile.saved'),
          ),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l = context.l10n;
    final advertised =
        DropleNetwork.shared.deviceName?.trim().isNotEmpty == true
        ? DropleNetwork.shared.deviceName!.trim()
        : advertisedDeviceName(_systemName, DeviceProfile.instance.customName);

    return Scaffold(
      appBar: AppBar(title: Text(l.t('profile.title'))),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 28),
              children: [
                Center(
                  child: Container(
                    width: 84,
                    height: 84,
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.1),
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: AppColors.primary.withValues(alpha: 0.25),
                      ),
                    ),
                    child: const Icon(
                      Icons.person_rounded,
                      size: 38,
                      color: AppColors.primary,
                    ),
                  ),
                ),
                const SizedBox(height: 14),
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.surfaceContainerHighest,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      l.t('profile.thisDevice'),
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: AppColors.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                AppCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(
                            Icons.devices_rounded,
                            size: 17,
                            color: AppColors.primary,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            l.t('profile.deviceName'),
                            style: theme.textTheme.labelSmall?.copyWith(
                              letterSpacing: 0.6,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Text(advertised, style: theme.textTheme.headlineSmall),
                      const SizedBox(height: 8),
                      Text(
                        l.t('profile.hint'),
                        style: theme.textTheme.bodySmall,
                      ),
                      if (_systemName.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text(
                          l.t('profile.systemName', {'name': _systemName}),
                          style: theme.textTheme.labelSmall,
                        ),
                      ],
                      const SizedBox(height: 16),
                      TextField(
                        controller: _nameController,
                        enabled: _ready && !_saving,
                        textInputAction: TextInputAction.done,
                        textCapitalization: TextCapitalization.words,
                        onSubmitted: (_) => _save(),
                        decoration: InputDecoration(
                          hintText: l.t('profile.placeholder'),
                        ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: _ready && !_saving ? _save : null,
                          child: Text(l.t('profile.save')),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
