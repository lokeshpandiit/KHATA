import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/storage_backup_service.dart';
import '../services/khata_sharing_service.dart';
import '../widgets/khata_widgets.dart';
import '../widgets/voice_dictation_field.dart';

class DocumentsScreen extends StatefulWidget {
  const DocumentsScreen({super.key});

  @override
  State<DocumentsScreen> createState() => _DocumentsScreenState();
}

class _DocumentsScreenState extends State<DocumentsScreen>
    with SingleTickerProviderStateMixin {
  final _storage = StorageBackupService.instance;
  late final TabController _tabs;

  List<Map<String, dynamic>> get _members => _storage.records('members');
  List<Map<String, dynamic>> get _products => _storage.records('products');

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _addMember() async {
    final controller = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Add Family Member'),
        content: TextField(
          controller: controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Member name'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, controller.text.trim()),
            child: const Text('Add'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;
    final now = DateTime.now();
    try {
      await _storage.addRecord('members', {
        'id': now.microsecondsSinceEpoch.toString(),
        'name': name,
        'documents': <String>[],
        'date': now.toIso8601String(),
      });
      if (mounted) setState(() {});
    } catch (error) {
      _error('Could not add member: $error');
    }
  }

  Future<void> _openMember(Map<String, dynamic> member) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MemberDocumentsScreen(member: member),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _addProduct() async {
    final added = await Navigator.of(context).push<bool>(
      MaterialPageRoute<bool>(builder: (_) => const AddProductScreen()),
    );
    if (added == true && mounted) setState(() {});
  }

  Future<void> _shareProduct(Map<String, dynamic> product) async {
    final paths = <String>[
      ...(product['billPhotos'] as List? ?? const []).whereType<String>(),
      if (product['billPhoto'] is String) product['billPhoto'] as String,
      ...(product['warrantyPhotos'] as List? ?? const []).whereType<String>(),
      if (product['warrantyPhoto'] is String) product['warrantyPhoto'] as String,
    ].toSet().where((path) => File(path).existsSync()).toList();
    await KhataSharingService.share(
      text: [
        'Product - ${product['name']}',
        if ((product['note'] as String? ?? '').isNotEmpty) 'Note: ${product['note']}',
      ].join('\n'),
      files: paths,
    );
  }

  void _error(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: TabBar(
              controller: _tabs,
              tabs: const [Tab(text: 'MEMBER'), Tab(text: 'PRODUCT')],
            ),
          ),
          Expanded(
            child: TabBarView(
              controller: _tabs,
              children: [
                _membersTab(),
                _productsTab(),
              ],
            ),
          ),
        ],
      );

  Widget _membersTab() => Scaffold(
        backgroundColor: Colors.transparent,
        body: _members.isEmpty
            ? emptyState('No family members', 'Add a member to manage their documents.')
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
                children: _members.map((member) {
                  final docs = (member['documents'] as List? ?? const []).length;
                  return Card(
                    child: ListTile(
                      leading: const CircleAvatar(child: Icon(Icons.person_outline)),
                      title: Text(member['name'] as String? ?? 'Member'),
                      subtitle: Text('$docs personal document${docs == 1 ? '' : 's'}'),
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => _openMember(member),
                    ),
                  );
                }).toList(),
              ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _addMember,
          icon: const Icon(Icons.person_add_alt_1),
          label: const Text('Add Member'),
        ),
      );

  Widget _productsTab() => Scaffold(
        backgroundColor: Colors.transparent,
        body: _products.isEmpty
            ? emptyState('No products', 'Add a purchased product and keep its bill and warranty.')
            : ListView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 90),
                children: _products.map((product) {
                  final bills = <String>[
                    ...(product['billPhotos'] as List? ?? const []).whereType<String>(),
                    if (product['billPhoto'] is String) product['billPhoto'] as String,
                  ].toSet().toList();
                  final warranties = <String>[
                    ...(product['warrantyPhotos'] as List? ?? const []).whereType<String>(),
                    if (product['warrantyPhoto'] is String) product['warrantyPhoto'] as String,
                  ].toSet().toList();
                  return Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  product['name'] as String? ?? 'Product',
                                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16),
                                ),
                              ),
                              IconButton(
                                tooltip: 'Share bill and warranty',
                                onPressed: () => _shareProduct(product),
                                icon: const Icon(Icons.share_outlined),
                              ),
                            ],
                          ),
                          if ((product['note'] as String? ?? '').isNotEmpty)
                            Text(product['note'] as String),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 12,
                            children: [
                              ...bills.map((path) => _productPhoto('Bill', path, onDelete: () => _deleteProductPhoto(product, path, warranty: false))),
                              ...warranties.map((path) => _productPhoto('Warranty', path, onDelete: () => _deleteProductPhoto(product, path, warranty: true))),
                            ],
                          ),
                          if (product['date'] is String)
                            Padding(
                              padding: const EdgeInsets.only(top: 8),
                              child: recordDateTime(product['date'] as String),
                            ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              ),
        floatingActionButton: FloatingActionButton.extended(
          onPressed: _addProduct,
          icon: const Icon(Icons.add),
          label: const Text('Add Product'),
        ),
      );

  Widget _productPhoto(
    String label,
    String path, {
    required VoidCallback onDelete,
  }) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Stack(
            alignment: Alignment.topRight,
            children: [
              InkWell(
                onTap: () => _preview(path),
                child: mediaThumbnail(path, size: 78),
              ),
              IconButton(
                tooltip: 'Delete $label photo',
                visualDensity: VisualDensity.compact,
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline, color: Colors.red),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(label, style: const TextStyle(fontSize: 12)),
        ],
      );

  Future<void> _deleteProductPhoto(
    Map<String, dynamic> product,
    String path, {
    required bool warranty,
  }) async {
    final label = (product['name'] as String? ?? 'Product').trim();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete photo?'),
        content: Text('Remove this ${warranty ? 'warranty' : 'bill'} photo from $label?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {});
    try {
      final listKey = warranty ? 'warrantyPhotos' : 'billPhotos';
      final legacyKey = warranty ? 'warrantyPhoto' : 'billPhoto';
      final photos = (product[listKey] as List? ?? const [])
          .whereType<String>()
          .where((item) => item != path)
          .toList();
      final legacy = product[legacyKey] == path
          ? (photos.isEmpty ? null : photos.first)
          : product[legacyKey];
      final updated = Map<String, dynamic>.from(product)
        ..[listKey] = photos
        ..[legacyKey] = legacy;
      await _storage.updateRecord('products', product['id'] as String, updated);
      if (!mounted) return;
      setState(() {});
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {
        _error('Photo removed from KHATA, but its file could not be deleted.');
        return;
      }
      _error('Photo deleted.');
    } catch (error) {
      _error('Could not delete photo: $error');
    }
  }

  Widget _sidePhoto(String label, String? path, VoidCallback onAdd) => InkWell(
        onTap: path == null ? onAdd : () => _preview(path),
        child: Container(
          height: 112,
          decoration: BoxDecoration(
            border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
            borderRadius: BorderRadius.circular(12),
          ),
          child: path == null
              ? Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  const Icon(Icons.add_a_photo_outlined),
                  const SizedBox(height: 6),
                  Text('Add $label'),
                ])
              : Stack(fit: StackFit.expand, children: [
                  ClipRRect(borderRadius: BorderRadius.circular(11),
                    child: Image.file(File(path), fit: BoxFit.cover)),
                  Positioned(left: 6, bottom: 6,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                      decoration: BoxDecoration(color: Colors.black87, borderRadius: BorderRadius.circular(6)),
                      child: Text(label, style: const TextStyle(color: Colors.white, fontSize: 11)),
                    )),
                  Positioned(right: 0, top: 0,
                    child: IconButton(
                      tooltip: 'Replace $label photo',
                      onPressed: onAdd,
                      icon: const Icon(Icons.edit, color: Colors.white),
                    )),
                ]),
        ),
      );

  void _preview(String path) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          backgroundColor: Colors.black,
          appBar: AppBar(
            backgroundColor: Colors.black,
            foregroundColor: Colors.white,
          ),
          body: Center(
            child: InteractiveViewer(
              child: Image.file(File(path), errorBuilder: (_, __, ___) {
                return const Icon(Icons.broken_image, color: Colors.white, size: 64);
              }),
            ),
          ),
        ),
      ),
    );
  }
}

class MemberDocumentsScreen extends StatefulWidget {
  const MemberDocumentsScreen({required this.member, super.key});

  final Map<String, dynamic> member;

  @override
  State<MemberDocumentsScreen> createState() => _MemberDocumentsScreenState();
}

class _MemberDocumentsScreenState extends State<MemberDocumentsScreen> {
  final _storage = StorageBackupService.instance;
  final _picker = ImagePicker();
  bool _busy = false;

  List<String> get _documents =>
      (widget.member['documents'] as List? ?? const []).cast<String>();

  List<Map<String, dynamic>> get _documentBundles =>
      (widget.member['documentBundles'] as List? ?? const [])
          .whereType<Map>()
          .map((item) => Map<String, dynamic>.from(item))
          .toList();

  Future<void> _addTwoSidedDocument() async {
    final label = await _askDocumentName();
    if (label == null || label.isEmpty) return;
    final bundle = <String, dynamic>{
      'id': DateTime.now().microsecondsSinceEpoch.toString(),
      'name': label,
      'front': null,
      'back': null,
      'date': DateTime.now().toIso8601String(),
    };
    if (mounted) setState(() {});
    await _captureBundleSide(bundle, 'front');
    if (!mounted) return;
    final addBack = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Back side'),
        content: const Text('Do you want to add the back-side photo now?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Later')),
          FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Add Back')),
        ],
      ),
    );
    if (addBack == true && mounted) await _captureBundleSide(bundle, 'back');
    await _saveBundle(bundle);
  }

  Future<void> _captureBundleSide(Map<String, dynamic> bundle, String side) async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Wrap(children: [
          ListTile(
            leading: const Icon(Icons.camera_alt_outlined),
            title: const Text('Take photo'),
            onTap: () => Navigator.pop(sheetContext, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choose from gallery'),
            onTap: () => Navigator.pop(sheetContext, ImageSource.gallery),
          ),
        ]),
      ),
    );
    if (source == null) return;
    try {
      final image = await _picker.pickImage(source: source, imageQuality: 90);
      if (image == null) return;
      final permanent = await _storage.keepFile(image.path, folder: 'Documents');
      bundle[side] = permanent;
      if (mounted) setState(() {});
    } catch (error) {
      _error('Could not add ${side == 'front' ? 'front' : 'back'} photo: $error');
    }
  }

  Future<void> _saveBundle(Map<String, dynamic> bundle) async {
    try {
      final bundles = _documentBundles;
      final index = bundles.indexWhere((item) => item['id'] == bundle['id']);
      if (index >= 0) {
        bundles[index] = bundle;
      } else {
        bundles.add(bundle);
      }
      await _storage.updateRecord('members', widget.member['id'] as String, {
        ...widget.member,
        'documentBundles': bundles,
      });
      widget.member['documentBundles'] = bundles;
      if (mounted) setState(() {});
    } catch (error) {
      _error('Could not save document: $error');
    }
  }

  Future<void> _shareBundle(Map<String, dynamic> bundle) async {
    final files = [bundle['front'], bundle['back']]
        .whereType<String>()
        .where((path) => File(path).existsSync())
        .toList();
    if (files.isEmpty) {
      _error('Add at least one side photo before sharing.');
      return;
    }
    await KhataSharingService.share(
      text: '${bundle['name']} - ${widget.member['name']} (Front & Back)',
      files: files,
    );
  }

  Future<void> _deleteBundle(Map<String, dynamic> bundle) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete document?'),
        content: Text('Delete "${bundle['name']}" and its front/back photos?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final bundles = _documentBundles
        ..removeWhere((item) => item['id'] == bundle['id']);
      await _storage.updateRecord('members', widget.member['id'] as String, {
        ...widget.member,
        'documentBundles': bundles,
      });
      widget.member['documentBundles'] = bundles;
      for (final path in [bundle['front'], bundle['back']].whereType<String>()) {
        final file = File(path);
        if (await file.exists()) await file.delete();
      }
      if (mounted) setState(() {});
    } catch (error) {
      _error('Could not delete document: $error');
    }
  }

  Future<String?> _askDocumentName() async {
    final controller = TextEditingController(text: 'Aadhaar Card');
    const names = ['Aadhaar Card', 'PAN Card', 'Voter ID', 'Driving Licence', 'Ration Card', 'Passport', 'Other'];
    String selected = 'Aadhaar Card';
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Name this document'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              initialValue: selected,
              decoration: const InputDecoration(labelText: 'Document type'),
              items: names.map((name) => DropdownMenuItem(value: name, child: Text(name))).toList(),
              onChanged: (value) => setDialogState(() {
                selected = value ?? selected;
                if (selected != 'Other') controller.text = selected;
                else controller.clear();
              }),
            ),
            const SizedBox(height: 10),
            TextField(controller: controller, decoration: const InputDecoration(labelText: 'Document name')),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            FilledButton(onPressed: () {
              final value = controller.text.trim();
              if (value.isNotEmpty) Navigator.pop(dialogContext, value);
            }, child: const Text('Continue')),
          ],
        ),
      ),
    );
    controller.dispose();
    return result;
  }

  Future<void> _addFromCameraOrGallery(ImageSource source) async {
    try {
      final paths = source == ImageSource.gallery
          ? (await _picker.pickMultiImage(imageQuality: 90)).map((image) => image.path).toList()
          : [if (await _picker.pickImage(source: source, imageQuality: 90) case final image?) image.path];
      if (paths.isNotEmpty) await _keepDocuments(paths);
    } catch (error) {
      _error('Could not add document: $error');
    }
  }

  Future<void> _addFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(allowMultiple: true);
      final paths = (result?.files ?? const []).map((file) => file.path).whereType<String>().toList();
      if (paths.isNotEmpty) await _keepDocuments(paths);
    } catch (error) {
      _error('Could not add document: $error');
    }
  }

  Future<void> _keepDocuments(List<String> paths) async {
    final label = await _askDocumentName();
    if (label == null || label.isEmpty) return;
    setState(() => _busy = true);
    try {
      final documents = [..._documents];
      final labels = Map<String, dynamic>.from(widget.member['documentNames'] as Map? ?? const {});
      for (var i = 0; i < paths.length; i++) {
        final permanent = await _storage.keepFile(paths[i], folder: 'Documents');
        documents.add(permanent);
        labels[permanent] = paths.length == 1 ? label : '$label ${i + 1}';
      }
      final updated = {...widget.member, 'documents': documents, 'documentNames': labels};
      await _storage.updateRecord('members', widget.member['id'] as String, updated);
      if (!mounted) return;
      setState(() {
        widget.member['documents'] = documents;
        widget.member['documentNames'] = labels;
      });
    } catch (error) {
      _error('Could not save document: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteDocument(String path) async {
    final labels = Map<String, dynamic>.from(
      widget.member['documentNames'] as Map? ?? const {},
    );
    final label = (labels[path] ?? path.split(Platform.pathSeparator).last).toString();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete document?'),
        content: Text('Are you sure you want to delete "$label" from this member?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    try {
      final documents = _documents.where((item) => item != path).toList();
      labels.remove(path);
      final updated = {
        ...widget.member,
        'documents': documents,
        'documentNames': labels,
      };
      await _storage.updateRecord('members', widget.member['id'] as String, updated);
      if (!mounted) return;
      setState(() {
        widget.member['documents'] = documents;
        widget.member['documentNames'] = labels;
      });
      try {
        final file = File(path);
        if (await file.exists()) await file.delete();
      } catch (_) {
        _error('Document removed from KHATA, but its file could not be deleted.');
        return;
      }
      _error('Document deleted.');
    } catch (error) {
      _error('Could not delete document: $error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _shareDocument(String path, String label) async {
    await KhataSharingService.share(text: '$label - Personal document', files: [path]);
  }

  void _error(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(widget.member['name'] as String? ?? 'Member')),
        body: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: Wrap(
                spacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _addFromCameraOrGallery(ImageSource.camera),
                    icon: const Icon(Icons.camera_alt_outlined),
                    label: const Text('Camera'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : () => _addFromCameraOrGallery(ImageSource.gallery),
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('Gallery'),
                  ),
                  OutlinedButton.icon(
                    onPressed: _busy ? null : _addFile,
                    icon: const Icon(Icons.attach_file),
                    label: const Text('File'),
                  ),
                  FilledButton.icon(
                    onPressed: _busy ? null : _addTwoSidedDocument,
                    icon: const Icon(Icons.credit_card_outlined),
                    label: const Text('Front / Back'),
                  ),
                ],
              ),
            ),
            if (_busy) const LinearProgressIndicator(),
            Expanded(
              child: _documentBundles.isEmpty && _documents.isEmpty
                  ? emptyState('No documents yet', 'Add this member’s personal documents.')
                  : ListView(
                      padding: const EdgeInsets.all(16),
                      children: [
                        ..._documentBundles.map((bundle) {
                          final front = bundle['front'] as String?;
                          final back = bundle['back'] as String?;
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(children: [
                                    Expanded(child: Text(bundle['name'] as String? ?? 'Document',
                                      style: const TextStyle(fontWeight: FontWeight.w700))),
                                    IconButton(
                                      tooltip: 'Share front and back together',
                                      onPressed: _busy ? null : () => _shareBundle(bundle),
                                      icon: const Icon(Icons.share_outlined),
                                    ),
                                    IconButton(
                                      tooltip: 'Delete document',
                                      onPressed: _busy ? null : () => _deleteBundle(bundle),
                                      icon: const Icon(Icons.delete_outline, color: Colors.red),
                                    ),
                                  ]),
                                  Row(children: [
                                    Expanded(child: _sidePhoto('FRONT', front, () async {
                                      await _captureBundleSide(bundle, 'front');
                                      await _saveBundle(bundle);
                                    })),
                                    const SizedBox(width: 12),
                                    Expanded(child: _sidePhoto('BACK', back, () async {
                                      await _captureBundleSide(bundle, 'back');
                                      await _saveBundle(bundle);
                                    })),
                                  ]),
                                ],
                              ),
                            ),
                          );
                        }),
                        ..._documents.map((path) {
                          final lowerPath = path.toLowerCase();
                          final isImage = ['.jpg', '.jpeg', '.png', '.webp'].any(lowerPath.endsWith);
                          final label = ((widget.member['documentNames'] as Map?)?[path] ??
                              path.split(Platform.pathSeparator).last).toString();
                          return Card(
                            child: ListTile(
                              leading: isImage ? mediaThumbnail(path, size: 48)
                                  : const CircleAvatar(child: Icon(Icons.description_outlined)),
                              title: Text(label),
                              onTap: isImage ? () => _preview(path) : () => _shareDocument(path, label),
                              trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                                IconButton(
                                  tooltip: 'Share document',
                                  icon: const Icon(Icons.share_outlined),
                                  onPressed: _busy ? null : () => _shareDocument(path, label),
                                ),
                                IconButton(
                                  tooltip: 'Delete document',
                                  icon: const Icon(Icons.delete_outline, color: Colors.red),
                                  onPressed: _busy ? null : () => _deleteDocument(path),
                                ),
                              ]),
                            ),
                          );
                        }),
                      ],
                    ),
            ),
          ],
        ),
      );

  void _preview(String path) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          appBar: AppBar(title: const Text('Document')),
          body: Center(child: InteractiveViewer(child: Image.file(File(path)))),
        ),
      ),
    );
  }
}

class AddProductScreen extends StatefulWidget {
  const AddProductScreen({super.key});

  @override
  State<AddProductScreen> createState() => _AddProductScreenState();
}

class _AddProductScreenState extends State<AddProductScreen> {
  final _storage = StorageBackupService.instance;
  final _picker = ImagePicker();
  final _name = TextEditingController();
  final _note = TextEditingController();
  final List<String> _billPhotos = [];
  final List<String> _warrantyPhotos = [];
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pick(bool warranty, ImageSource source) async {
    try {
      final images = source == ImageSource.gallery
          ? await _picker.pickMultiImage(imageQuality: 90)
          : [if (await _picker.pickImage(source: source, imageQuality: 90) case final image?) image];
      final target = warranty ? _warrantyPhotos : _billPhotos;
      for (final image in images) {
        target.add(await _storage.keepFile(image.path, folder: 'Documents'));
      }
      if (mounted) setState(() {});
    } catch (error) {
      _error('Could not save product photos: $error');
    }
  }

  Future<void> _pickBillFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(type: FileType.image, allowMultiple: true);
      for (final file in result?.files ?? const []) {
        if (file.path != null) _billPhotos.add(await _storage.keepFile(file.path!, folder: 'Documents'));
      }
      if (mounted) setState(() {});
    } catch (error) {
      _error('Could not save bill images: $error');
    }
  }

  void _error(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  Future<void> _save() async {
    if (_name.text.trim().isEmpty) {
      _error('Enter a product name');
      return;
    }
    setState(() => _saving = true);
    try {
      final now = DateTime.now();
      await _storage.addRecord('products', {
        'id': now.microsecondsSinceEpoch.toString(),
        'name': _name.text.trim(),
        'note': _note.text.trim(),
        'billPhoto': _billPhotos.isEmpty ? null : _billPhotos.first,
        'billPhotos': _billPhotos,
        'warrantyPhoto': _warrantyPhotos.isEmpty ? null : _warrantyPhotos.first,
        'warrantyPhotos': _warrantyPhotos,
        'date': now.toIso8601String(),
      });
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      _error('Could not save product: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _photoPicker(String title, bool warranty) {
    final paths = warranty ? _warrantyPhotos : _billPhotos;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: const TextStyle(fontWeight: FontWeight.w700)),
        Wrap(spacing: 8, children: [
          TextButton.icon(onPressed: () => _pick(warranty, ImageSource.camera),
            icon: const Icon(Icons.camera_alt_outlined), label: const Text('Camera')),
          TextButton.icon(onPressed: warranty ? () => _pick(warranty, ImageSource.gallery) : _pickBillFile,
            icon: const Icon(Icons.photo_library_outlined), label: const Text('Add multiple')),
        ]),
        if (paths.isNotEmpty)
          Wrap(spacing: 6, children: paths.map((path) => mediaThumbnail(path, size: 76)).toList()),
      ],
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Add Product')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: _name,
              decoration: const InputDecoration(labelText: 'Product name'),
              textCapitalization: TextCapitalization.words,
            ),
            const SizedBox(height: 12),
            VoiceDictationField(
              controller: _note,
              label: 'Note',
            ),
            const SizedBox(height: 18),
            _photoPicker('Bill Photo', false),
            const SizedBox(height: 14),
            _photoPicker('Warranty Card Photo', true),
            const SizedBox(height: 22),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Saving…' : 'Save Product'),
            ),
          ],
        ),
      );
}
