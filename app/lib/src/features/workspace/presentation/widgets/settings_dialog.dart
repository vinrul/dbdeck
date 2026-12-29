import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/dbdeck_theme.dart';
import '../../../../core/widgets/dbdeck_logo.dart';
import '../../state/workspace_controller.dart';

/// Clean Minimalist Settings modal covering Appearance, Editor, Data Grid,
/// Safety & Privacy, and About / Legal links.
class SettingsDialog extends StatelessWidget {
  const SettingsDialog({super.key, required this.controller});

  final WorkspaceController controller;

  static const String appVersion = '1.0.0';
  static const String websiteUrl = 'https://dbdeck.vinrul.my.id';
  static const String privacyUrl = 'https://dbdeck.vinrul.my.id/privacy/';
  static const String githubUrl = 'https://github.com/vinrul/dbdeck';

  @override
  Widget build(BuildContext context) {
    final c = context.deckColors;
    final screen = MediaQuery.sizeOf(context);
    final isCompact = screen.width < 600;

    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final ctrl = controller;
        return Dialog(
          backgroundColor: c.surface,
          insetPadding:
              isCompact
                  ? const EdgeInsets.symmetric(horizontal: 12, vertical: 18)
                  : const EdgeInsets.symmetric(horizontal: 40, vertical: 28),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: c.border),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: isCompact ? screen.width : 580,
              maxHeight: screen.height * 0.88,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Container(
                  padding: const EdgeInsets.fromLTRB(18, 14, 10, 12),
                  decoration: BoxDecoration(
                    border: Border(bottom: BorderSide(color: c.border)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.settings_outlined, size: 20, color: c.accent),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Settings',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: c.textPrimary,
                              ),
                            ),
                            Text(
                              'Appearance, editor, data grid & privacy preferences',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: c.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        key: const Key('settings_close_btn'),
                        onPressed: () => Navigator.of(context).pop(),
                        icon: const Icon(Icons.close_rounded, size: 20),
                      ),
                    ],
                  ),
                ),

                // Scrollable Body
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: EdgeInsets.all(isCompact ? 14 : 18),
                    children: [
                      _sectionLabel(c, 'APPEARANCE'),
                      _settingsCard(
                        c,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Theme Mode',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: c.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: SegmentedButton<ThemeMode>(
                                key: const Key('settings_theme_selector'),
                                showSelectedIcon: !isCompact,
                                segments: const [
                                  ButtonSegment(
                                    value: ThemeMode.light,
                                    icon: Icon(
                                      Icons.light_mode_outlined,
                                      size: 16,
                                    ),
                                    label: Text('Light'),
                                  ),
                                  ButtonSegment(
                                    value: ThemeMode.dark,
                                    icon: Icon(
                                      Icons.dark_mode_outlined,
                                      size: 16,
                                    ),
                                    label: Text('Dark'),
                                  ),
                                  ButtonSegment(
                                    value: ThemeMode.system,
                                    icon: Icon(
                                      Icons.brightness_auto_outlined,
                                      size: 16,
                                    ),
                                    label: Text('System'),
                                  ),
                                ],
                                selected: {ctrl.themeMode},
                                onSelectionChanged:
                                    (s) => ctrl.setThemeMode(s.first),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      _sectionLabel(c, 'QUERY EDITOR'),
                      _settingsCard(
                        c,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Editor Font Size',
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: c.textPrimary,
                                    ),
                                  ),
                                ),
                                Text(
                                  '${ctrl.editorFontSize.toStringAsFixed(1)} pt',
                                  style: TextStyle(
                                    fontFamily: DbDeckTheme.monoFontFamily,
                                    fontSize: 12,
                                    color: c.accent,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            SizedBox(
                              width: double.infinity,
                              child: SegmentedButton<double>(
                                key: const Key('settings_font_size_selector'),
                                showSelectedIcon: false,
                                segments: const [
                                  ButtonSegment(
                                    value: 12.0,
                                    label: Text('Compact (12)'),
                                  ),
                                  ButtonSegment(
                                    value: 13.5,
                                    label: Text('Default (13.5)'),
                                  ),
                                  ButtonSegment(
                                    value: 15.0,
                                    label: Text('Large (15)'),
                                  ),
                                ],
                                selected: {
                                  const [12.0, 13.5, 15.0].contains(
                                        ctrl.editorFontSize,
                                      )
                                      ? ctrl.editorFontSize
                                      : 13.5,
                                },
                                onSelectionChanged:
                                    (s) => ctrl.setEditorFontSize(s.first),
                              ),
                            ),
                            const SizedBox(height: 14),
                            Divider(height: 1, color: c.border),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Default Query Row Limit',
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: c.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        'Max rows fetched by custom SQL console queries',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: c.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                DropdownButton<int>(
                                  key: const Key('settings_row_limit_dropdown'),
                                  value:
                                      const [200, 500, 1000, 5000].contains(
                                            ctrl.defaultQueryRowLimit,
                                          )
                                          ? ctrl.defaultQueryRowLimit
                                          : 500,
                                  underline: const SizedBox.shrink(),
                                  dropdownColor: c.surfaceElevated,
                                  style: TextStyle(
                                    fontFamily: DbDeckTheme.uiFontFamily,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: c.textPrimary,
                                  ),
                                  items: const [
                                    DropdownMenuItem(
                                      value: 200,
                                      child: Text('200 rows'),
                                    ),
                                    DropdownMenuItem(
                                      value: 500,
                                      child: Text('500 rows'),
                                    ),
                                    DropdownMenuItem(
                                      value: 1000,
                                      child: Text('1,000 rows'),
                                    ),
                                    DropdownMenuItem(
                                      value: 5000,
                                      child: Text('5,000 rows'),
                                    ),
                                  ],
                                  onChanged: (v) {
                                    if (v != null) {
                                      ctrl.setDefaultQueryRowLimit(v);
                                    }
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      _sectionLabel(c, 'DATA GRID'),
                      _settingsCard(
                        c,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Default Rows Per Page',
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: c.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        'Applied when opening any table tab',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: c.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                DropdownButton<int>(
                                  key: const Key('settings_page_size_dropdown'),
                                  value:
                                      const [50, 100, 250, 500].contains(
                                            ctrl.defaultPageSize,
                                          )
                                          ? ctrl.defaultPageSize
                                          : 100,
                                  underline: const SizedBox.shrink(),
                                  dropdownColor: c.surfaceElevated,
                                  style: TextStyle(
                                    fontFamily: DbDeckTheme.uiFontFamily,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: c.textPrimary,
                                  ),
                                  items: const [
                                    DropdownMenuItem(
                                      value: 50,
                                      child: Text('50 rows'),
                                    ),
                                    DropdownMenuItem(
                                      value: 100,
                                      child: Text('100 rows'),
                                    ),
                                    DropdownMenuItem(
                                      value: 250,
                                      child: Text('250 rows'),
                                    ),
                                    DropdownMenuItem(
                                      value: 500,
                                      child: Text('500 rows'),
                                    ),
                                  ],
                                  onChanged: (v) {
                                    if (v != null) {
                                      ctrl.setGlobalDefaultPageSize(v);
                                    }
                                  },
                                ),
                              ],
                            ),
                            if (ctrl.savedTablePageSizeCount > 0) ...[
                              const SizedBox(height: 10),
                              Divider(height: 1, color: c.border),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      '${ctrl.savedTablePageSizeCount} per-table page size override(s)',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: c.textSecondary,
                                      ),
                                    ),
                                  ),
                                  TextButton(
                                    key: const Key(
                                      'settings_reset_table_page_sizes_btn',
                                    ),
                                    onPressed: ctrl.resetSavedTablePageSizes,
                                    child: const Text('Reset'),
                                  ),
                                ],
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      _sectionLabel(c, 'SAFETY & PRIVACY'),
                      _settingsCard(
                        c,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Production Auto-Downgrade',
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: c.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        'Default idle timer to revert Prod back to Read mode',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: c.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 10),
                                DropdownButton<int>(
                                  key: const Key(
                                    'settings_auto_downgrade_dropdown',
                                  ),
                                  value: ctrl.defaultAutoDowngradeMinutes ?? 0,
                                  underline: const SizedBox.shrink(),
                                  dropdownColor: c.surfaceElevated,
                                  style: TextStyle(
                                    fontFamily: DbDeckTheme.uiFontFamily,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: c.textPrimary,
                                  ),
                                  items: const [
                                    DropdownMenuItem(
                                      value: 0,
                                      child: Text('Off'),
                                    ),
                                    DropdownMenuItem(
                                      value: 5,
                                      child: Text('5 min'),
                                    ),
                                    DropdownMenuItem(
                                      value: 15,
                                      child: Text('15 min'),
                                    ),
                                    DropdownMenuItem(
                                      value: 30,
                                      child: Text('30 min'),
                                    ),
                                  ],
                                  onChanged: (v) {
                                    if (v != null) {
                                      ctrl.setDefaultAutoDowngradeMinutes(
                                        v == 0 ? null : v,
                                      );
                                    }
                                  },
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Divider(height: 1, color: c.border),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Query History (${ctrl.queryHistory.length})',
                                        style: TextStyle(
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w600,
                                          color: c.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        'Stored locally on this device only',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: c.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                OutlinedButton(
                                  key: const Key('settings_clear_history_btn'),
                                  onPressed:
                                      ctrl.queryHistory.isEmpty
                                          ? null
                                          : ctrl.clearQueryHistory,
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: c.danger,
                                    minimumSize: const Size(36, 34),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                    ),
                                  ),
                                  child: const Text('Clear'),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: c.successSoft,
                                borderRadius: BorderRadius.circular(9),
                              ),
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.verified_user_outlined,
                                    size: 16,
                                    color: c.success,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Passwords & SSH keys are encrypted in OS Keychain / Android Keystore. Zero telemetry or ads.',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        color: c.success,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),

                      _sectionLabel(c, 'ABOUT DBDECK'),
                      _settingsCard(
                        c,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                const DbDeckLogo(size: 36, borderRadius: 9),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'DBDeck v$appVersion',
                                        style: TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                          color: c.textPrimary,
                                        ),
                                      ),
                                      Text(
                                        'Native Database Manager · Built with Rust & Flutter',
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: c.textMuted,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Divider(height: 1, color: c.border),
                            const SizedBox(height: 8),
                            _linkRow(
                              context,
                              c,
                              icon: Icons.public_rounded,
                              label: 'Website',
                              url: websiteUrl,
                            ),
                            _linkRow(
                              context,
                              c,
                              icon: Icons.privacy_tip_outlined,
                              label: 'Privacy Policy',
                              url: privacyUrl,
                            ),
                            _linkRow(
                              context,
                              c,
                              icon: Icons.code_rounded,
                              label: 'GitHub & Support',
                              url: githubUrl,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _sectionLabel(DbDeckColors c, String title) {
    return Padding(
      padding: const EdgeInsets.only(left: 2, bottom: 6),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.7,
          color: c.textMuted,
        ),
      ),
    );
  }

  Widget _settingsCard(DbDeckColors c, {required Widget child}) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: c.surfaceSubtle.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: c.border),
      ),
      child: child,
    );
  }

  Widget _linkRow(
    BuildContext context,
    DbDeckColors c, {
    required IconData icon,
    required String label,
    required String url,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 16, color: c.textSecondary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
                Text(
                  url,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontFamily: DbDeckTheme.monoFontFamily,
                    fontSize: 11,
                    color: c.accent,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Copy $label URL',
            visualDensity: VisualDensity.compact,
            onPressed: () {
              Clipboard.setData(ClipboardData(text: url));
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text('Copied $label URL'),
                  duration: const Duration(seconds: 2),
                ),
              );
            },
            icon: const Icon(Icons.copy_rounded, size: 16),
          ),
        ],
      ),
    );
  }
}
