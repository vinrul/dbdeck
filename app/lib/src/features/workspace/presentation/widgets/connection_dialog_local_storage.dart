part of 'connection_dialog.dart';

extension _ConnectionDialogLocalStorage on _ConnectionDialogState {
  Widget _buildLocalFileDatabaseSection(
    DbDeckColors c, {
    required bool isCompactPhone,
  }) {
    final extLabel = LocalDbStorage.defaultExtension(_engine);
    final isDuck = _engine == DbEngineKind.duckDb;
    final pathText = _sqlitePathCtrl.text.trim();
    final targetExists =
        _localDbMode == _LocalDbMode.createNew &&
        pathText.isNotEmpty &&
        pathText != ':memory:' &&
        File(pathText).existsSync();

    return Material(
      color: c.surfaceSubtle,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.storage_rounded, size: 17, color: c.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '${_engine.label} Storage Mode',
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: c.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<_LocalDbMode>(
              key: const Key('local_db_mode_selector'),
              showSelectedIcon: !isCompactPhone,
              segments: [
                ButtonSegment(
                  value: _LocalDbMode.createNew,
                  icon:
                      isCompactPhone
                          ? null
                          : const Icon(
                            Icons.add_circle_outline_rounded,
                            size: 16,
                          ),
                  label: const Text('Create New'),
                ),
                ButtonSegment(
                  value: _LocalDbMode.openExisting,
                  icon:
                      isCompactPhone
                          ? null
                          : const Icon(Icons.folder_open_rounded, size: 16),
                  label: const Text('Open File'),
                ),
                ButtonSegment(
                  value: _LocalDbMode.inMemory,
                  icon:
                      isCompactPhone
                          ? null
                          : const Icon(Icons.memory_rounded, size: 16),
                  label: const Text('In-Memory'),
                ),
              ],
              selected: {_localDbMode},
              onSelectionChanged: (selection) {
                final next = selection.first;
                _update(() {
                  _localDbMode = next;
                  _testMessage = null;
                  _localFileNotice = null;
                  if (next == _LocalDbMode.createNew) {
                    if (_sqlitePathCtrl.text.trim().isEmpty ||
                        _sqlitePathCtrl.text.trim() == ':memory:') {
                      _customCreatePath = false;
                      _syncCreateFilePathFromName();
                    }
                  } else if (next == _LocalDbMode.openExisting) {
                    if (_sqlitePathCtrl.text.trim() == ':memory:') {
                      _sqlitePathCtrl.clear();
                    }
                  } else {
                    _sqlitePathCtrl.text = ':memory:';
                  }
                });
              },
            ),
          ),
          const SizedBox(height: 12),
          if (_localDbMode == _LocalDbMode.createNew) ...[
            TextFormField(
              key: const Key('new_db_filename_field'),
              controller: _newDbFileNameCtrl,
              autocorrect: false,
              enableSuggestions: false,
              smartQuotesType: SmartQuotesType.disabled,
              smartDashesType: SmartDashesType.disabled,
              decoration: InputDecoration(
                labelText: 'New ${_engine.label} File Name',
                hintText: isDuck ? 'analytics.duckdb' : 'my_database.db',
                helperText: 'Auto-appends $extLabel if omitted',
              ),
              onChanged: (value) {
                _update(() {
                  _customCreatePath = false;
                  _syncCreateFilePathFromName();
                });
              },
              validator:
                  (v) =>
                      (_localDbMode == _LocalDbMode.createNew &&
                              _sqlitePathCtrl.text.trim().isEmpty &&
                              (v == null || v.trim().isEmpty))
                          ? 'File name is required'
                          : null,
            ),
            const SizedBox(height: 10),
            if (isCompactPhone) ...[
              TextFormField(
                key: const Key('sqlite_path_field'),
                controller: _sqlitePathCtrl,
                autocorrect: false,
                enableSuggestions: false,
                smartQuotesType: SmartQuotesType.disabled,
                smartDashesType: SmartDashesType.disabled,
                style: const TextStyle(
                  fontFamily: DbDeckTheme.monoFontFamily,
                  fontSize: 12,
                ),
                decoration: InputDecoration(
                  labelText: 'Destination File Path',
                  hintText:
                      isDuck
                          ? '/path/to/analytics.duckdb'
                          : '/path/to/app.db',
                ),
                onChanged: (_) {
                  _update(() {
                    _customCreatePath = true;
                  });
                },
                validator: (v) {
                  if (_localDbMode != _LocalDbMode.createNew) return null;
                  final trimmed = v?.trim() ?? '';
                  if (trimmed.isEmpty || trimmed == ':memory:') {
                    return 'Enter a file path for the new database';
                  }
                  return null;
                },
              ),
              if (!LocalDbStorage.isMobile ||
                  widget.onPickNewDbPath != null) ...[
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: OutlinedButton.icon(
                    key: const Key('create_db_save_as_btn'),
                    onPressed: _pickNewDatabaseSaveLocation,
                    icon: const Icon(Icons.save_as_outlined, size: 17),
                    label: const Text('Save As...'),
                  ),
                ),
              ],
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextFormField(
                      key: const Key('sqlite_path_field'),
                      controller: _sqlitePathCtrl,
                      autocorrect: false,
                      enableSuggestions: false,
                      smartQuotesType: SmartQuotesType.disabled,
                      smartDashesType: SmartDashesType.disabled,
                      style: const TextStyle(
                        fontFamily: DbDeckTheme.monoFontFamily,
                        fontSize: 12,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Destination File Path',
                        hintText:
                            isDuck
                                ? '/path/to/analytics.duckdb'
                                : '/path/to/app.db',
                      ),
                      onChanged: (_) {
                        _update(() {
                          _customCreatePath = true;
                        });
                      },
                      validator: (v) {
                        if (_localDbMode != _LocalDbMode.createNew) return null;
                        final trimmed = v?.trim() ?? '';
                        if (trimmed.isEmpty || trimmed == ':memory:') {
                          return 'Enter a file path for the new database';
                        }
                        return null;
                      },
                    ),
                  ),
                  if (!LocalDbStorage.isMobile ||
                      widget.onPickNewDbPath != null) ...[
                    const SizedBox(width: 10),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: OutlinedButton.icon(
                        key: const Key('create_db_save_as_btn'),
                        onPressed: _pickNewDatabaseSaveLocation,
                        icon: const Icon(Icons.save_as_outlined, size: 17),
                        label: const Text('Save As...'),
                      ),
                    ),
                  ],
                ],
              ),
            const SizedBox(height: 8),
            if (targetExists)
              Container(
                key: const Key('create_db_exists_warning'),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: c.warningSoft,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: c.warning.withValues(alpha: 0.35)),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 16,
                      color: c.warning,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'A file already exists at this path — connecting will open the existing database without overwriting it.',
                        style: TextStyle(fontSize: 11.5, color: c.warning),
                      ),
                    ),
                  ],
                ),
              )
            else
              Text(
                LocalDbStorage.isMobile
                    ? 'Stored in DBDeck persistent workspace (full WAL & offline support). Export a copy anytime from Backup & Restore.'
                    : 'Creates a new ${_engine.label} database file (and missing folders) when you connect.',
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.35,
                  color: c.textSecondary,
                ),
              ),
          ] else if (_localDbMode == _LocalDbMode.openExisting) ...[
            if (isCompactPhone) ...[
              TextFormField(
                key: const Key('sqlite_path_field'),
                controller: _sqlitePathCtrl,
                autocorrect: false,
                enableSuggestions: false,
                smartQuotesType: SmartQuotesType.disabled,
                smartDashesType: SmartDashesType.disabled,
                style: const TextStyle(
                  fontFamily: DbDeckTheme.monoFontFamily,
                  fontSize: 12,
                ),
                decoration: InputDecoration(
                  labelText: 'Existing ${_engine.label} File Path',
                  hintText:
                      isDuck
                          ? '/path/to/analytics.duckdb'
                          : '/path/to/app.db',
                ),
                validator: (v) {
                  if (_localDbMode != _LocalDbMode.openExisting) {
                    return null;
                  }
                  final trimmed = v?.trim() ?? '';
                  if (trimmed.isEmpty || trimmed == ':memory:') {
                    return 'Choose or enter an existing database file path';
                  }
                  return null;
                },
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  key: const Key('open_db_choose_file_btn'),
                  onPressed: _pickSqliteFile,
                  icon: const Icon(Icons.folder_open_rounded, size: 17),
                  label: const Text('Choose File'),
                ),
              ),
            ] else
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextFormField(
                      key: const Key('sqlite_path_field'),
                      controller: _sqlitePathCtrl,
                      autocorrect: false,
                      enableSuggestions: false,
                      smartQuotesType: SmartQuotesType.disabled,
                      smartDashesType: SmartDashesType.disabled,
                      style: const TextStyle(
                        fontFamily: DbDeckTheme.monoFontFamily,
                        fontSize: 12,
                      ),
                      decoration: InputDecoration(
                        labelText: 'Existing ${_engine.label} File Path',
                        hintText:
                            isDuck
                                ? '/path/to/analytics.duckdb'
                                : '/path/to/app.db',
                      ),
                      validator: (v) {
                        if (_localDbMode != _LocalDbMode.openExisting) {
                          return null;
                        }
                        final trimmed = v?.trim() ?? '';
                        if (trimmed.isEmpty || trimmed == ':memory:') {
                          return 'Choose or enter an existing database file path';
                        }
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: OutlinedButton.icon(
                      key: const Key('open_db_choose_file_btn'),
                      onPressed: _pickSqliteFile,
                      icon: const Icon(Icons.folder_open_rounded, size: 17),
                      label: const Text('Choose File'),
                    ),
                  ),
                ],
              ),
            const SizedBox(height: 6),
            CheckboxListTile(
              key: const Key('open_db_import_workspace_checkbox'),
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: _importPickedToWorkspace,
              onChanged:
                  (v) => _update(() => _importPickedToWorkspace = v ?? false),
              title: Text(
                'Import picked file into DBDeck persistent workspace',
                style: TextStyle(fontSize: 12, color: c.textPrimary),
              ),
              subtitle: Text(
                LocalDbStorage.isMobile
                    ? 'Recommended on Android/iOS so edits persist safely outside temporary file-picker caches.'
                    : 'Keep unchecked to open and edit the file directly in its original folder.',
                style: TextStyle(fontSize: 11, color: c.textMuted),
              ),
            ),
            if (_localFileNotice != null) ...[
              const SizedBox(height: 4),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 7,
                ),
                decoration: BoxDecoration(
                  color: c.accentSoft,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _localFileNotice!,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: c.accent,
                  ),
                ),
              ),
            ],
          ] else ...[
            Container(
              key: const Key('in_memory_info_card'),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.border),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Icon(Icons.memory_rounded, size: 18, color: c.accent),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Runs a temporary in-memory ${_engine.label} database (:memory:). Data stays in RAM and is cleared on disconnect — use Backup & Restore to save a $extLabel snapshot or .sql dump anytime.',
                      style: TextStyle(
                        fontSize: 12,
                        height: 1.4,
                        color: c.textSecondary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
      ),
    );
  }

}
