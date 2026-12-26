import 'package:flutter/material.dart';

import '../../core/constants/app_colors.dart';
import '../../core/enums/app_enums.dart';
import '../../models/energy_models.dart';
import '../../providers/app_provider.dart';

Future<bool> showRoomEditDialog(
  BuildContext context,
  AppProvider provider,
  RoomModel room,
) async {
  final loads = provider.loads.where((l) => l.roomId == room.id).toList();
  final result = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _RoomEditDialog(
      provider: provider,
      room: room,
      initialLoads: loads,
    ),
  );
  return result == true;
}

class _EditableLoadItem {
  final String? existingId;
  final TextEditingController nameController;
  LoadCategory category;
  bool essential;
  bool controllable;
  final int? relayChannel;
  final bool sharedCircuit;

  _EditableLoadItem({
    this.existingId,
    required String name,
    required this.category,
    required this.essential,
    required this.controllable,
    this.relayChannel,
    this.sharedCircuit = false,
  }) : nameController = TextEditingController(text: name);

  void dispose() => nameController.dispose();
}

class _RoomEditDialog extends StatefulWidget {
  final AppProvider provider;
  final RoomModel room;
  final List<LoadModel> initialLoads;

  const _RoomEditDialog({
    required this.provider,
    required this.room,
    required this.initialLoads,
  });

  @override
  State<_RoomEditDialog> createState() => _RoomEditDialogState();
}

class _RoomEditDialogState extends State<_RoomEditDialog> {
  late final TextEditingController _nameController;
  late final TextEditingController _typeController;
  late final List<_EditableLoadItem> _items;
  final List<String> _deletedIds = [];

  bool _saving = false;
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.room.name);
    _typeController = TextEditingController(text: widget.room.type);
    _items = widget.initialLoads
        .map(
          (l) => _EditableLoadItem(
            existingId: l.id,
            name: l.name,
            category: l.category,
            essential: l.essential,
            controllable: l.controllable,
            relayChannel: l.relayChannel,
            sharedCircuit: l.sharedCircuit,
          ),
        )
        .toList();
  }

  @override
  void dispose() {
    _nameController.dispose();
    _typeController.dispose();
    for (final item in _items) {
      item.dispose();
    }
    super.dispose();
  }

  void _addAppliance() {
    setState(() {
      _validationError = null;
      _items.add(
        _EditableLoadItem(
          name: '',
          category: LoadCategory.lighting,
          essential: false,
          controllable: false,
        ),
      );
    });
  }

  void _removeAppliance(int index) {
    final removed = _items.removeAt(index);
    if (removed.existingId != null) {
      _deletedIds.add(removed.existingId!);
    }
    removed.dispose();
    setState(() => _validationError = null);
  }

  Future<void> _save() async {
    final roomName = _nameController.text.trim();
    if (roomName.isEmpty) {
      setState(() => _validationError = 'Room name cannot be empty.');
      return;
    }

    for (final item in _items) {
      if (item.nameController.text.trim().isEmpty) {
        setState(
          () => _validationError = 'Every appliance must have a name.',
        );
        return;
      }
    }

    setState(() {
      _saving = true;
      _validationError = null;
    });

    final drafts = <LoadDraft>[
      for (final id in _deletedIds)
        LoadDraft(
          existingId: id,
          name: '',
          category: LoadCategory.other,
          deleted: true,
        ),
      for (final item in _items)
        LoadDraft(
          existingId: item.existingId,
          name: item.nameController.text.trim(),
          category: item.category,
          essential: item.essential,
          controllable: item.relayChannel != null && item.controllable,
          relayChannel: item.relayChannel,
        ),
    ];

    final ok = await widget.provider.saveRoomChanges(
      roomId: widget.room.id,
      name: roomName,
      type: _typeController.text.trim(),
      loadDrafts: drafts,
    );

    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() {
        _saving = false;
        _validationError =
            widget.provider.error ?? 'Failed to save changes.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final onSurface = theme.colorScheme.onSurface;
    final persistsToDb = widget.provider.repository.persistsToBackend;

    return Dialog(
      backgroundColor: theme.cardColor,
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 24),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: BorderSide(color: theme.dividerColor.withValues(alpha: .75)),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 540, maxHeight: 720),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 12, 12),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: .14),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    child: const Icon(
                      Icons.edit_outlined,
                      color: AppColors.primary,
                      size: 19,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Edit Room & Appliances',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Channel ID: ${widget.room.id}'
                          '${widget.room.sensorHint != null ? ' · ${widget.room.sensorHint}' : ''}',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: onSurface.withValues(alpha: .55),
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(false),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: theme.dividerColor.withValues(alpha: .5)),
            // Scrollable Body
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (!persistsToDb)
                      Container(
                        margin: const EdgeInsets.only(bottom: 14),
                        padding: const EdgeInsets.all(11),
                        decoration: BoxDecoration(
                          color: AppColors.warning.withValues(alpha: .10),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: AppColors.warning.withValues(alpha: .28),
                          ),
                        ),
                        child: const Row(
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              color: AppColors.warning,
                              size: 16,
                            ),
                            SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                'Direct device mode: edits stay active for this session. Connect to the Flask backend database to persist across restarts.',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: AppColors.warning,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    TextField(
                      controller: _nameController,
                      enabled: !_saving,
                      maxLength: 80,
                      decoration: const InputDecoration(
                        labelText: 'Room name',
                        hintText: 'e.g. Room 1, Workshop, Bedroom',
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _typeController,
                      enabled: !_saving,
                      maxLength: 80,
                      decoration: const InputDecoration(
                        labelText: 'Room type / description',
                        hintText: 'e.g. Motor, LED, LED + Motor',
                        counterText: '',
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Appliances (${_items.length})',
                            style: theme.textTheme.titleSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _saving ? null : _addAppliance,
                          icon: const Icon(
                            Icons.add_rounded,
                            size: 18,
                            color: AppColors.primary,
                          ),
                          label: const Text(
                            'Add appliance',
                            style: TextStyle(
                              color: AppColors.primary,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_items.isEmpty)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: onSurface.withValues(alpha: .03),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: theme.dividerColor.withValues(alpha: .4),
                          ),
                        ),
                        child: Text(
                          'No appliances in this room. Tap "Add appliance" to configure one.',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: onSurface.withValues(alpha: .55),
                          ),
                        ),
                      )
                    else
                      ..._items.asMap().entries.map((entry) {
                        final idx = entry.key;
                        final item = entry.value;
                        return Container(
                          key: ValueKey(item.existingId ?? 'new_$idx'),
                          margin: const EdgeInsets.only(bottom: 12),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: onSurface.withValues(alpha: .03),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: theme.dividerColor.withValues(alpha: .5),
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: item.nameController,
                                      enabled: !_saving,
                                      maxLength: 80,
                                      decoration: const InputDecoration(
                                        labelText: 'Appliance name',
                                        hintText: 'e.g. LED, Motor, Ceiling Fan',
                                        isDense: true,
                                        counterText: '',
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  IconButton(
                                    tooltip: 'Remove appliance',
                                    icon: const Icon(
                                      Icons.delete_outline_rounded,
                                      color: AppColors.critical,
                                      size: 20,
                                    ),
                                    onPressed: _saving
                                        ? null
                                        : () => _removeAppliance(idx),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              DropdownButtonFormField<LoadCategory>(
                                initialValue: item.category,
                                dropdownColor: theme.cardColor,
                                decoration: const InputDecoration(
                                  labelText: 'Appliance type',
                                  isDense: true,
                                ),
                                items: LoadCategory.values
                                    .map(
                                      (cat) => DropdownMenuItem<LoadCategory>(
                                        value: cat,
                                        child: Text(cat.label),
                                      ),
                                    )
                                    .toList(),
                                onChanged: _saving
                                    ? null
                                    : (val) {
                                        if (val != null) {
                                          setState(() => item.category = val);
                                        }
                                      },
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 8,
                                runSpacing: 6,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                children: [
                                  FilterChip(
                                    label: const Text('Essential'),
                                    selected: item.essential,
                                    selectedColor:
                                        AppColors.primary.withValues(alpha: .16),
                                    checkmarkColor: AppColors.primary,
                                    onSelected: _saving
                                        ? null
                                        : (v) => setState(
                                            () => item.essential = v),
                                  ),
                                  if (item.relayChannel != null)
                                    FilterChip(
                                      label: Text(
                                        'Relay Ch ${item.relayChannel}',
                                      ),
                                      selected: item.controllable,
                                      selectedColor: AppColors.success
                                          .withValues(alpha: .16),
                                      checkmarkColor: AppColors.success,
                                      onSelected: _saving
                                          ? null
                                          : (v) => setState(
                                              () => item.controllable = v),
                                    )
                                  else
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: onSurface.withValues(alpha: .06),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        'No hardware relay mapped',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color:
                                              onSurface.withValues(alpha: .55),
                                        ),
                                      ),
                                    ),
                                  if (item.sharedCircuit)
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: AppColors.warning
                                            .withValues(alpha: .12),
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: const Text(
                                        'Shared sensor',
                                        style: TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.warning,
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        );
                      }),
                    if (_validationError != null) ...[
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: AppColors.critical.withValues(alpha: .10),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: AppColors.critical.withValues(alpha: .28),
                          ),
                        ),
                        child: Text(
                          _validationError!,
                          style: const TextStyle(
                            color: AppColors.critical,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            Divider(height: 1, color: theme.dividerColor.withValues(alpha: .5)),
            // Footer buttons
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 14),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _saving
                        ? null
                        : () => Navigator.of(context).pop(false),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: _saving ? null : _save,
                    child: _saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text(
                            'Save changes',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
