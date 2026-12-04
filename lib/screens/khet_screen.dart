import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/contact_picker_service.dart';
import '../services/khata_sharing_service.dart';
import '../services/storage_backup_service.dart';
import '../services/saved_contact_service.dart';
import '../widgets/khata_widgets.dart';
import '../widgets/plot_selector.dart';
import '../widgets/multi_plot_selector.dart';
import '../widgets/farm_fields.dart';
import '../services/future_date_reminder_prompt.dart';
import '../widgets/voice_dictation_field.dart';

class KhetScreen extends StatefulWidget {
  const KhetScreen({super.key});

  @override
  State<KhetScreen> createState() => _KhetScreenState();
}

class _KhetScreenState extends State<KhetScreen> {
  final _storage = StorageBackupService.instance;
  String _tab = 'ALL';
  String _month = 'All months';
  String _seasonFilter = 'All seasons';
  int? _yearFilter;


  List<Map<String, dynamic>> get _entries => _storage.records('khet');
  List<Map<String, dynamic>> get _contacts => _storage.records('contacts');

  String _plotLabel(dynamic id) => plotLabelForId(_storage, id);

  double _amount(dynamic value) {
    if (value is num) return value.toDouble();
    return double.tryParse((value ?? '').toString().replaceAll(',', '').replaceAll('₹', '').trim()) ?? 0;
  }

  double _balance(Map<String, dynamic> row) {
    final value = row['balance'];
    if (value is num) return value.toDouble();
    return (_amount(row['totalAmount'] ?? row['price']) - _amount(row['paidAmount']))
        .clamp(0, double.infinity).toDouble();
  }

  List<Map<String, dynamic>> get _filtered {
    return _entries.where((row) {
      final date = DateTime.tryParse(row['date'] as String? ?? '');
      final category = row['type'] as String? ?? '';
      final isPending = category == 'TRACTOR' ? _balance(row) > 0 : category == 'KHET_PURCHASE' && _purchaseBalance(row) > 0;
      final isPersonWaterLedger = category == 'PANI' && row['ledgerMode'] == 'PERSON';
      final isPurchase = category == 'KHET_PURCHASE' || category == 'KHET_PURCHASE_PAYMENT' || category == 'KHET_STOCK_USE';
      final typeMatch = _tab == 'ALL' ||
          (_tab == 'PENDING'
              ? isPending
              : _tab == 'PURCHASE'
                  ? isPurchase
                  : _tab == 'KUA'
                      ? (category == 'KUA' && row['direction'] == 'Dusre ne hamara kua chalaya') ||
                          (isPersonWaterLedger && row['direction'] == 'Diya')
                      : category == _tab);
      final monthMatch = _month == 'All months' ||
          (date != null && monthKey(date) == _month);
      final seasonMatch = _seasonFilter == 'All seasons' || row['season'] == _seasonFilter;
      final yearMatch = _yearFilter == null ||
          (date != null ? date.year == _yearFilter : row['year'] == _yearFilter);
      return typeMatch && monthMatch && seasonMatch && yearMatch;
    }).toList()
      ..sort((a, b) => (b['date'] as String).compareTo(a['date'] as String));
  }

  Future<void> _addEntry() async {
    if (_tab == 'ALL') {
      await _chooseEntryType();
    } else if (_tab == 'PENDING') {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => const AddTractorWorkScreen(),
      ));
    } else if (_tab == 'KUA') {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const AddKuaHisabScreen()));
    } else if (_tab == 'PANI') {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => const AddPaniScreen()),
      );
    } else if (_tab == 'TRACTOR') {
      await Navigator.of(context).push(MaterialPageRoute<void>(
        builder: (_) => const AddTractorWorkScreen(),
      ));
    } else if (_tab == 'PURCHASE') {
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const KhetPurchaseScreen()));
    } else {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => AddKhetItemScreen(type: _tab),
        ),
      );
    }
    if (mounted) setState(() {});
  }

  Future<void> _chooseEntryType() async {
    final type = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Wrap(
          children: ['KUA', 'TRACTOR', 'OTHER']
              .map((item) => ListTile(
                    leading: Icon(item == 'TRACTOR' ? Icons.agriculture : Icons.add_circle_outline),
                    title: Text(item),
                    onTap: () => Navigator.pop(context, item),
                  ))
              .toList(),
        ),
      ),
    );
    if (type == null || !mounted) return;
    setState(() => _tab = type);
    await _addEntry();
  }

  Future<void> _addContact() async {
    try {
      final picked = await ContactPickerService.pickPhoneContact();
      if (picked == null) return;
      final phone = KhataSharingService.normalizePhone(picked['phone']!);
      final existing = _contacts.where(
        (item) => KhataSharingService.normalizePhone((item['phone'] ?? '').toString()) == phone,
      );
      if (existing.isEmpty) {
        final now = DateTime.now();
        await _storage.addRecord('contacts', {
          'id': now.microsecondsSinceEpoch.toString(),
          'name': picked['name'],
          'phone': picked['phone'],
          'date': now.toIso8601String(),
        });
      }
      if (mounted) setState(() {});
    } catch (error) {
      _error('Could not pick contact: $error');
    }
  }

  void _error(String message) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
    }
  }

  List<Map<String, dynamic>> _vendorPurchases(dynamic vendorId) => _entries.where((r) => r['type']=='KHET_PURCHASE' && r['vendorId']==vendorId).toList();
  List<Map<String, dynamic>> _vendorPayments(dynamic vendorId) => _entries.where((r) => r['type']=='KHET_PURCHASE_PAYMENT' && r['vendorId']==vendorId).toList();
  double _vendorBalance(dynamic vendorId) {
    final p=_vendorPurchases(vendorId);
    return p.fold<double>(0,(s,r)=>s+_amount(r['totalAmount'])-_amount(r['paidAmount']))-
      _vendorPayments(vendorId).fold<double>(0,(s,r)=>s+_amount(r['amount']));
  }
  double _purchaseBalance(Map<String,dynamic> purchase) {
    final purchases=_vendorPurchases(purchase['vendorId'])..sort((a,b)=>(a['invoiceDate']??a['date']??'').toString().compareTo((b['invoiceDate']??b['date']??'').toString()));
    var pay=_vendorPayments(purchase['vendorId']).fold<double>(0,(s,r)=>s+_amount(r['amount']));
    for(final p in purchases){
      var balance=(_amount(p['totalAmount'])-_amount(p['paidAmount'])).clamp(0,double.infinity).toDouble();
      final applied=pay<balance?pay:balance;balance-=applied;pay-=applied;
      if(p['id']==purchase['id'])return balance;
    }
    return _balance(purchase);
  }
  Widget _vendorNetCards(){
    final ids=_entries.where((r)=>r['type']=='KHET_PURCHASE').map((r)=>r['vendorId']).where((id)=>id!=null).toSet();
    if(ids.isEmpty)return const SizedBox.shrink();
    return SizedBox(height:108,child:ListView(scrollDirection:Axis.horizontal,padding:const EdgeInsets.symmetric(horizontal:12),children:ids.map((id){
      final purchases=_vendorPurchases(id);final name=(purchases.first['vendorName']??'Shop').toString();final balance=_vendorBalance(id);
      return SizedBox(width:220,child:Card(child:InkWell(onTap:()=>_showVendorLedger(id),child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text(name,style:const TextStyle(fontWeight:FontWeight.w800)),const Spacer(),
        Text(balance>=0?'Pending ₹${balance.toStringAsFixed(0)}':'Advance ₹${balance.abs().toStringAsFixed(0)}',style:TextStyle(fontWeight:FontWeight.w800,color:balance>0?Colors.red:Colors.green)),
        const Text('Tap to open vendor khata',style:TextStyle(fontSize:11)),
      ])))));
    }).toList()));
  }
  Future<void> _showVendorLedger(dynamic vendorId)async{
    final p=_vendorPurchases(vendorId);if(p.isEmpty)return;
    await Navigator.of(context).push(MaterialPageRoute<void>(builder:(_)=>KhetVendorLedgerScreen(vendorId:vendorId.toString(),vendorName:(p.first['vendorName']??'Shop').toString())));
    if(mounted)setState((){});
  }
  Future<void> _usePurchaseStock(Map<String,dynamic> purchase)async{
    final available=(_amount(purchase['quantity'])-_entries.where((r)=>r['type']=='KHET_STOCK_USE'&&r['purchaseId']==purchase['id']).fold<double>(0,(s,r)=>s+_amount(r['quantityUsed']))).clamp(0,double.infinity).toDouble();
    if(available<=0){_error('Is purchase ka stock poora use ho chuka hai.');return;}
    final qty=TextEditingController();String? plotId;DateTime date=DateTime.now();
    final result=await showDialog<Map<String,dynamic>>(context:context,builder:(ctx)=>StatefulBuilder(builder:(ctx,setD){
      final plots=_storage.records('plots').where((p)=>p['isMine']!=false).toList();
      return AlertDialog(title:Text('Use ${purchase['title']} in Khet'),content:Column(mainAxisSize:MainAxisSize.min,children:[
        Text('Available ${available.toStringAsFixed(2)} ${purchase['unit']??''}'),
        TextField(controller:qty,keyboardType:const TextInputType.numberWithOptions(decimal:true),decoration:const InputDecoration(labelText:'Quantity used')),
        DropdownButtonFormField<String>(value:plotId,decoration:const InputDecoration(labelText:'Killa'),items:plots.map((p)=>DropdownMenuItem(value:p['id'].toString(),child:Text(plotLabel(p)))).toList(),onChanged:(v)=>setD(()=>plotId=v)),
        OutlinedButton(onPressed:()async{final p=await showDatePicker(context:ctx,initialDate:date,firstDate:DateTime(DateTime.now().year-8),lastDate:DateTime(DateTime.now().year+8));if(p!=null)setD(()=>date=p);},child:Text('Use date: ${dateLabel(date)}')),
      ]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Cancel')),FilledButton(onPressed:(){final n=double.tryParse(qty.text);if(n!=null&&n>0&&n<=available&&plotId!=null)Navigator.pop(ctx,{'qty':n,'plot':plotId,'date':date});},child:const Text('Save'))]);
    }));
    qty.dispose();if(result==null)return;
    final cycle=_cropCycleForDate(_storage,result['plot'] as String,result['date'] as DateTime);
    final q=_amount(purchase['quantity']);final unitCost=_amount(purchase['totalAmount'])/(q<=0?1:q);
    await _storage.addRecord('khet',{'id':DateTime.now().microsecondsSinceEpoch.toString(),'type':'KHET_STOCK_USE','purchaseId':purchase['id'],'title':purchase['title'],'purchaseCategory':purchase['purchaseCategory'],'quantityUsed':result['qty'],'unit':purchase['unit'],'price':unitCost*(result['qty'] as double),'plotId':result['plot'],'cropCycleId':cycle?['cropCycleId'],'cropAtUse':cycle?['cropName']??cycle?['title'],'vendorId':purchase['vendorId'],'vendorName':purchase['vendorName'],'date':(result['date'] as DateTime).toIso8601String(),'note':'Purchase date: ${purchase['invoiceDate']}'});
    if(mounted)setState((){});
  }
  bool _isPersonWaterLedger(Map<String, dynamic> row) =>
      row['type'] == 'PANI' && row['ledgerMode'] == 'PERSON';

  List<Map<String, dynamic>> _personWaterRows(dynamic contactId) => _entries
      .where((row) => _isPersonWaterLedger(row) && row['contactId'] == contactId)
      .toList();

  int _personWaterTotal(List<Map<String, dynamic>> rows, String direction) =>
      rows.where((row) => row['direction'] == direction).fold<int>(
        0,
        (sum, row) => sum + ((row['minutes'] as num?)?.toInt() ?? 0),
      );

  int _personWaterTotalByWell(
    List<Map<String, dynamic>> rows,
    String direction,
    String wellType,
  ) =>
      rows.where((row) =>
          row['direction'] == direction && row['wellType'] == wellType).fold<int>(
        0,
        (sum, row) => sum + ((row['minutes'] as num?)?.toInt() ?? 0),
      );

  Widget _personWaterNetCards() {
    final cards = <Widget>[];
    for (final contact in _contacts) {
      final rows = _personWaterRows(contact['id']);
      if (rows.isEmpty) continue;
      final moneyRows = rows.where((row) => row['settlementMode'] != 'WATER').toList();
      final barterRows = rows.where((row) => row['settlementMode'] == 'WATER').toList();
      final given = _personWaterTotal(moneyRows, 'Diya');
      final taken = _personWaterTotal(moneyRows, 'Liya');
      final solarNet = _personWaterTotalByWell(moneyRows, 'Diya', 'Solar') -
          _personWaterTotalByWell(moneyRows, 'Liya', 'Solar');
      final dieselNet = _personWaterTotalByWell(moneyRows, 'Diya', 'Diesel') -
          _personWaterTotalByWell(moneyRows, 'Liya', 'Diesel');
      int exchangeNet(String kind) => barterRows.where((row) =>
          row['waterExchangeType'] == kind).fold<int>(0, (sum, row) {
        final minutes = (row['minutes'] as num?)?.toInt() ?? 0;
        return sum + (row['direction'] == 'Diya' ? minutes : row['direction'] == 'Liya' ? -minutes : 0);
      });
      final kuaNet = exchangeNet('Kua');
      final naharNet = exchangeNet('Nahar');
      final net = solarNet + dieselNet;
      cards.add(Card(
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(children: [
                  Expanded(child: Text(
                    (contact['name'] ?? 'व्यक्ति').toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  )),
                  IconButton(
                    tooltip: 'व्यक्ति का नेट हिसाब शेयर करें',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _shareNet(contact),
                    icon: const Icon(Icons.share_outlined, size: 19),
                  ),
                ]),
                if (moneyRows.isNotEmpty) Text('पैसों वाला पानी · दिया: +${formatMinutes(given)}   लिया: −${formatMinutes(taken)}', style: const TextStyle(fontSize: 12)),
                if (moneyRows.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text('☀️ सोलर: ${formatSignedMinutes(solarNet)}   ⛽ डीजल: ${formatSignedMinutes(dieselNet)}', style: const TextStyle(fontSize: 11)),
                  const SizedBox(height: 5),
                  Text('NET (पैसों वाला पानी): ${formatSignedMinutes(net)}', style: TextStyle(fontWeight: FontWeight.w900, color: net > 0 ? Colors.green : net < 0 ? Colors.red : Colors.black54)),
                ],
                if (barterRows.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text('💧 कुएँ का पानी: ${formatSignedMinutes(kuaNet)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  Text('💧 नहर का पानी: ${formatSignedMinutes(naharNet)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                ],
              ],
            ),
          ),
        ),
      );
    }
    if (cards.isEmpty) {
      return const Padding(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text('व्यक्ति के पानी का हिसाब यहाँ दिखाई देगा।',
              style: TextStyle(color: Colors.black54, fontSize: 12)),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.only(bottom: 6),
            child: Text('व्यक्ति-wise पानी का नेट हिसाब',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
          ),
          ...cards,
        ],
      ),
    );
  }

  Future<void> _sharePani(Map<String, dynamic> row) async {
    final date = DateTime.tryParse(row['date'] as String? ?? '');
    final contact = _contacts.where((item) => item['id'] == row['contactId']).toList();
    final phone = (row['contactPhone'] ?? (contact.isEmpty ? null : contact.first['phone']))?.toString();
    final note = (row['note'] as String? ?? '').trim();
    var includeNote = false;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Share Pani Hisab'),
          content: CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: includeNote,
            onChanged: note.isEmpty
                ? null
                : (value) => setDialogState(() => includeNote = value ?? false),
            title: const Text('Note bhi bhejna hai?'),
            subtitle: Text(
              note.isEmpty ? 'Is entry mein koi note nahi hai.' : note,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Share'),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true) return;

    final prefs = await SharedPreferences.getInstance();
    final template = prefs.getString(row['direction'] == 'Liya' ? 'pani_received_message' : 'pani_given_message') ??
        (row['direction'] == 'Liya' ? 'Maine {naam} se {minute} minute pani liya. Date: {date}' : 'Maine {naam} ko {minute} minute pani diya. Date: {date}');
    final contactName = (row['contact'] ?? 'samne wale').toString();
    final minuteText = formatMinutes((row['minutes'] as num?)?.toInt() ?? 0);
    final dateText = date == null ? '' : dateLabel(date);
    final customized = template
        .replaceAll('{naam}', contactName)
        .replaceAll('{minute}', minuteText)
        .replaceAll('{date}', dateText);
    await KhataSharingService.share(
      phone: phone,
      text: [
        customized,
        if (row['wellType'] != null) 'Kua: ${row['wellType']}' else 'Source: ${row['source']}',
        if (row['plotId'] != null && _plotLabel(row['plotId']).isNotEmpty) 'Killa: ${_plotLabel(row['plotId'])}',
        if (row['wetKyaris'] != null) 'Kyari: ${row['wetKyaris']} bheegi, ${row['remainingKyaris']} baaki',
        if (row['season'] != null || row['year'] != null) 'Season: ${row['season'] ?? ''} ${row['year'] ?? ''}',
        if (includeNote && note.isNotEmpty) 'Note: $note',
      ].join('\n'),
    );
  }

  Future<void> _shareKhet(Map<String, dynamic> row) async {
    final date = DateTime.tryParse(row['date'] as String? ?? '');
    final files = _paths(row, 'itemPhotos', 'itemPhoto') +
        _paths(row, 'billPhotos', 'billPhoto');
    await KhataSharingService.share(
      text: [
        'Khet Hisab - ${_storage.senderName}',
        'Type: ${row['type']}',
        if (row['plotId'] != null && _plotLabel(row['plotId']).isNotEmpty) 'Killa: ${_plotLabel(row['plotId'])}',
        if (row['season'] != null || row['year'] != null) 'Season: ${row['season'] ?? ''} ${row['year'] ?? ''}',
        if (row['purpose'] != null) 'Dawai type: ${row['purpose']}',
        if (row['cropAtUse'] != null) 'Current crop: ${row['cropAtUse']}',
        if (row['kyariNumber'] != null) 'Kyari: ${row['kyariNumber']}',
        if ((row['title'] as String? ?? '').isNotEmpty) 'Name: ${row['title']}',
        if ((row['price'] as String? ?? '').isNotEmpty) 'Price: ₹${row['price']}',
        if ((row['note'] as String? ?? '').isNotEmpty) 'Note: ${row['note']}',
        if (date != null) 'Date: ${dateLabel(date)} ${timeLabel(date)}',
      ].join('\n'),
      files: files,
    );
  }

  List<String> _paths(Map<String, dynamic> row, String listKey, String legacyKey) {
    final list = (row[listKey] as List? ?? const []).whereType<String>().toList();
    final legacy = row[legacyKey];
    if (legacy is String && legacy.isNotEmpty && !list.contains(legacy)) list.insert(0, legacy);
    return list.where((path) => File(path).existsSync()).toList();
  }

  Future<void> _shareTractor(Map<String, dynamic> row) async {
    final due = DateTime.tryParse(row['dueDate'] as String? ?? '');
    final files = (_paths(row, 'billPhotos', 'billPhoto') +
        _paths(row, 'itemPhotos', 'itemPhoto')).toSet().toList();
    await KhataSharingService.share(
      phone: row['customerPhone'] as String?,
      text: [
        '🚜 ट्रैक्टर का हिसाब',
        'काम: ${row['work'] ?? ''}',
        'कुल बिल: ₹${_amount(row['totalAmount']).toStringAsFixed(0)}',
        'जमा: ₹${_amount(row['paidAmount']).toStringAsFixed(0)}',
        'बाकी: ₹${_balance(row).toStringAsFixed(0)}',
        if (due != null) 'भुगतान की अंतिम तारीख: ${DateFormat('dd MMM yyyy').format(due)}',
      ].join('\n'),
      files: files,
    );
  }

  Future<void> _shareNet(Map<String, dynamic> contact) async {
    final rows = _personWaterRows(contact['id']);
    final balances = <String, int>{'Solar': 0, 'Diesel': 0, 'Kua': 0, 'Nahar': 0};
    for (final row in rows) {
      final source = (row['settlementMode'] == 'WATER' ? (row['waterExchangeType'] ?? 'Kua') : (row['wellType'] ?? 'Solar')).toString();
      final minutes = (row['minutes'] as num?)?.toInt() ?? 0;
      final delta = row['direction'] == 'Diya' ? minutes : row['direction'] == 'Liya' ? -minutes : 0;
      balances[source] = (balances[source] ?? 0) + delta;
    }
    final totalNet = balances['Solar']! + balances['Diesel']!;
    await KhataSharingService.share(
      phone: contact['phone'] as String?,
      text: [
        'Pani Net Hisab - ${_storage.senderName}',
        'पैसों वाला पानी — Solar: ${formatSignedMinutes(balances['Solar'] ?? 0)}',
        'पैसों वाला पानी — Diesel: ${formatSignedMinutes(balances['Diesel'] ?? 0)}',
        'बदले में पानी — कुआँ: ${formatSignedMinutes(balances['Kua'] ?? 0)}',
        'बदले में पानी — नहर: ${formatSignedMinutes(balances['Nahar'] ?? 0)}',
        'Money-water NET: ${formatSignedMinutes(totalNet)}',
      ].join('\n'),
    );
  }

  Future<void> _deletePaniEntry(Map<String, dynamic> row) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Delete Pani entry?'),
        content: Text(
          'Kya ' + (row['contact'] ?? 'Contact').toString() + ' ki ' + (row['direction'] ?? '').toString() + ' wali ' +
          formatMinutes((row['minutes'] as num?)?.toInt() ?? 0) + ' entry delete karni hai? Delete karne ke baad yeh pani hisab/net balance mein nahi dikhegi.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: Colors.red), onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Delete')),
        ],
      ),
    );
    if (confirmed != true) return;
    await _storage.deleteRecord('khet', row['id'] as String);
    if (mounted) setState(() {});
  }

  Future<void> _recordTractorPayment(Map<String, dynamic> row) async {
    final controller = TextEditingController();
    final noteController = TextEditingController();
    String direction = 'Diya';
    DateTime paymentDate = DateTime.now();
    final oldPaid = _amount(row['paidAmount']);
    final total = _amount(row['totalAmount'] ?? row['price']);
    final before = (total - oldPaid).clamp(0, double.infinity).toDouble();
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text('Payment · ${row['customerName'] ?? row['ownerName'] ?? row['contact'] ?? 'Tractor'}'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Total ₹${total.toStringAsFixed(0)} · Pehle baki ₹${before.toStringAsFixed(0)}'),
            DropdownButtonFormField<String>(
              value: direction,
              decoration: const InputDecoration(labelText: 'Payment type'),
              items: const [
                DropdownMenuItem(value: 'Diya', child: Text('💸 Paise diye')),
                DropdownMenuItem(value: 'Liya', child: Text('💰 Paise wapas liye')),
              ],
              onChanged: (v) => setDialogState(() => direction = v ?? direction),
            ),
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: InputDecoration(labelText: direction == 'Diya' ? 'Amount given (₹)' : 'Amount received back (₹)'),
            ),
            TextField(controller: noteController, decoration: const InputDecoration(labelText: 'Note (optional)')),
            OutlinedButton.icon(
              icon: const Icon(Icons.calendar_today),
              label: Text('Date: ${DateFormat('dd MMM yyyy').format(paymentDate)}'),
              onPressed: () async {
                final picked = await showDatePicker(
                  context: dialogContext,
                  initialDate: paymentDate,
                  firstDate: DateTime(2000),
                  lastDate: DateTime.now().add(const Duration(days: 3650)),
                );
                if (picked != null) setDialogState(() => paymentDate = picked);
              },
            ),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            FilledButton(
              onPressed: () {
                final value = double.tryParse(controller.text.trim()) ?? 0;
                final limit = direction == 'Diya' ? before : oldPaid;
                if (value <= 0 || value > limit + 0.009) {
                  ScaffoldMessenger.of(dialogContext).showSnackBar(
                    SnackBar(content: Text('1 se ₹${limit.toStringAsFixed(0)} ke beech amount bharein')),
                  );
                  return;
                }
                Navigator.pop(dialogContext, {
                  'amount': value,
                  'direction': direction,
                  'date': paymentDate,
                  'note': noteController.text.trim(),
                });
              },
              child: const Text('Save payment'),
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    noteController.dispose();
    if (result == null) return;
    final amount = result['amount'] as double;
    direction = result['direction'] as String;
    final paid = direction == 'Diya' ? oldPaid + amount : oldPaid - amount;
    final balance = (total - paid).clamp(0, double.infinity).toDouble();
    final paymentDateIso = (result['date'] as DateTime).toIso8601String();
    final updated = Map<String, dynamic>.from(row)
      ..['paidAmount'] = paid
      ..['balance'] = balance
      ..['status'] = balance <= 0 ? 'PAID' : (paid > 0 ? 'PARTIAL' : 'PENDING')
      ..['payments'] = [
        ...(row['payments'] as List? ?? const []),
        {
          'amount': amount,
          'direction': direction,
          'date': paymentDateIso,
          'enteredAt': DateTime.now().toIso8601String(),
          'isInitial': false,
          'note': result['note'],
          'balanceBefore': before,
          'balanceAfter': balance,
        },
      ]
      ..['updatedAt'] = DateTime.now().toIso8601String();
    await _storage.updateRecord('khet', row['id'] as String, updated);
    if (mounted) setState(() {});
  }

    @override
  Widget build(BuildContext context) {
    final months = availableMonths(_entries);
    if (!months.contains(_month)) _month = 'All months';
    final rows = _filtered;
    const tabs = ['ALL', 'KUA', 'TRACTOR', 'OTHER'];
    final addLabel = switch (_tab) {
      'DAWAI' => 'Add Dawai',
      'KHAD' => 'Add Khaad',
      'FASAL' => 'Add Fasal',
      'HARA_BEEJ' => 'Add Hara Beej',
      'PANI' => 'Add Pani',
      'TRACTOR' || 'PENDING' => 'Add Tractor',
      'KUA' => 'Add Kua Hisab',
      'PURCHASE' => 'Add Purchase',
      'OTHER' => 'Add Other',
      _ => 'Add',
    };
    return Scaffold(
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
            child: Column(
              children: [
                monthFilter(_month, months, (value) {
                  if (value != null) setState(() => _month = value);
                }),
                const SizedBox(height: 8),
                Row(children: [
                  Expanded(child: DropdownButtonFormField<String>(
                    initialValue: _seasonFilter,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Season', isDense: true),
                    items: const [
                      DropdownMenuItem(value: 'All seasons', child: Text('All seasons')),
                      DropdownMenuItem(value: 'Rabi', child: Text('Rabi')),
                      DropdownMenuItem(value: 'Kharif', child: Text('Kharif')),
                    ],
                    onChanged: (value) => setState(() => _seasonFilter = value ?? 'All seasons'),
                  )),
                  const SizedBox(width: 8),
                  Expanded(child: DropdownButtonFormField<int?>(
                    initialValue: _yearFilter,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Year', isDense: true),
                    items: [
                      const DropdownMenuItem<int?>(value: null, child: Text('All years')),
                      ...List.generate(9, (i) => DateTime.now().year - 3 + i)
                        .map((year) => DropdownMenuItem<int?>(value: year, child: Text(year.toString()))),
                    ],
                    onChanged: (value) => setState(() => _yearFilter = value),
                  )),
                ]),
                const SizedBox(height: 10),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: tabs.map((tab) => Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ChoiceChip(
                        label: Text(tab),
                        selected: _tab == tab,
                        onSelected: (_) => setState(() => _tab = tab),
                      ),
                    )).toList(),
                  ),
                ),
              ],
            ),
          ),
          if (_tab == 'PANI')
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Align(
                alignment: Alignment.centerLeft,
                child: OutlinedButton.icon(
                  onPressed: _addContact,
                  icon: const Icon(Icons.person_add_alt_1),
                  label: const Text('+ Pick Phone Contact'),
                ),
              ),
            ),
          if (_tab == 'PANI') _personWaterNetCards(),
          if (_tab == 'PURCHASE') _vendorNetCards(),
          Expanded(
            child: rows.isEmpty
                ? emptyState(
                    _tab == 'PENDING' ? 'No pending payments' : 'No Khet entries',
                    _tab == 'PENDING' ? 'Tractor work balances will appear here.' : 'Add farm and water records here.',
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                    children: _buildGroups(rows),
                  ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _addEntry,
        icon: const Icon(Icons.add),
        label: Text(addLabel),
      ),
    );
  }

  List<Widget> _buildGroups(List<Map<String, dynamic>> rows) {
    final groups = <String, List<Map<String, dynamic>>>{};
    for (final row in rows) {
      final date = DateTime.tryParse(row['date'] as String? ?? '');
      final label = date == null ? 'Date unavailable' : dateLabel(date);
      groups.putIfAbsent(label, () => []).add(row);
    }
    return groups.entries.expand((group) => [
      Padding(
        padding: const EdgeInsets.only(top: 12, bottom: 6),
        child: Text(group.key, style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF176B52))),
      ),
      ...group.value.map(_entryCard),
    ]).toList();
  }

  Widget _entryCard(Map<String, dynamic> row) {
    if (row['type'] == 'KHET_STOCK_USE') {
      final d=DateTime.tryParse(row['date'] as String? ?? '');
      return Card(child:ListTile(leading:const CircleAvatar(child:Icon(Icons.grass_outlined)),title:Text('Stock use · ${row['title']}'),subtitle:Text('${row['quantityUsed']} ${row['unit']??''} · ${row['plotId']==null?'-':_plotLabel(row['plotId'])} · ₹${_amount(row['price']).toStringAsFixed(0)}${d==null?'':' · ${dateLabel(d)}'}')));
    }
    if (row['type'] == 'KHET_PURCHASE_PAYMENT') {
      final d=DateTime.tryParse(row['date'] as String? ?? '');
      return Card(child:ListTile(leading:const CircleAvatar(child:Icon(Icons.payments_outlined)),title:Text('Payment · ${row['vendorName']??'Vendor'}'),subtitle:Text('₹${_amount(row['amount']).toStringAsFixed(0)} paid${d==null?'':' · ${dateLabel(d)}'}')));
    }
    if (row['type'] == 'KHET_PURCHASE') {
      final balance=_purchaseBalance(row);final d=DateTime.tryParse(row['invoiceDate'] as String? ?? row['date'] as String? ?? '');
      final photos=_paths(row,'itemPhotos','itemPhoto')+_paths(row,'billPhotos','billPhoto');
      return Card(margin:const EdgeInsets.only(bottom:9),child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
        Row(children:[const CircleAvatar(child:Icon(Icons.shopping_bag_outlined)),const SizedBox(width:8),Expanded(child:Text('${row['title']} · ${row['vendorName']}',style:const TextStyle(fontWeight:FontWeight.w800))),Text(balance<=0?'PAID':'PENDING',style:TextStyle(color:balance>0?Colors.red:Colors.green,fontWeight:FontWeight.bold))]),
        Text('${row['purchaseCategory']} · ${row['quantity']} ${row['unit']}'),
        Text('Bill date: ${d==null?'-':dateLabel(d)}'),
        Wrap(spacing:10,children:[Text('Bill ₹${_amount(row['totalAmount']).toStringAsFixed(0)}'),Text('Paid ₹${_amount(row['paidAmount']).toStringAsFixed(0)}'),Text('Pending ₹${balance.toStringAsFixed(0)}')]),
        if(balance>0&&row['dueDate']!=null)Text('Due: ${dateLabel(DateTime.parse(row['dueDate']))}',style:const TextStyle(color:Colors.deepOrange)),
        if(photos.isNotEmpty)Wrap(spacing:6,children:photos.toSet().map((p)=>InkWell(onTap:()=>_preview(p),child:mediaThumbnail(p,size:64))).toList()),
        Wrap(spacing:8,children:[OutlinedButton.icon(onPressed:()=>_showVendorLedger(row['vendorId']),icon:const Icon(Icons.account_balance_wallet_outlined),label:const Text('Vendor Khata')),if(_amount(row['quantity'])>0)FilledButton.tonalIcon(onPressed:()=>_usePurchaseStock(row),icon:const Icon(Icons.grass_outlined),label:const Text('Use in Khet'))]),
      ])));
    }
    if (row['type'] == 'KUA') {
      final mins = (row['wellMinutes'] as Map? ?? const {}).entries
          .map((e) => '${e.key}: ${formatMinutes((e.value as num).toInt())}').join(' · ');
      final cash = _amount(row['cashAmount']);
      final paid = _amount(row['cashPaid']);
      final balance = (cash - paid).clamp(0, double.infinity).toDouble();
      final waterOwed = _amount(row['waterOwedMinutes'] ?? row['exchangeMinutes']).toInt();
      final waterHistory = (row['waterExchangeHistory'] as List? ?? const []).whereType<Map>().toList();
      final waterReturned = waterHistory.fold<int>(0, (sum, item) => sum + _amount(item['minutes']).toInt());
      final waterLeft = (waterOwed - waterReturned).clamp(0, 999999);
      final waterLog = waterHistory.map((item) {
        final d = DateTime.tryParse((item['date'] ?? '').toString());
        return '${d == null ? '' : dateLabel(d)}: ${formatMinutes(_amount(item['minutes']).toInt())} liya · baki ${formatMinutes(_amount(item['balanceAfter']).toInt())}';
      }).join(' | ');
      return Card(margin: const EdgeInsets.only(bottom: 9), child: ListTile(
        leading: const CircleAvatar(child: Icon(Icons.water_drop_outlined)),
        title: Text((row['contact'] ?? 'Kua hisab').toString()),
        subtitle: Text('${row['direction'] ?? ''}\n$mins\nPani lena baki: ${formatMinutes(waterLeft)} · Cash ₹${cash.toStringAsFixed(0)} · Paid ₹${paid.toStringAsFixed(0)} · Baaki ₹${balance.toStringAsFixed(0)}${waterLog.isEmpty ? '' : '\nWater history: $waterLog'}'),
        isThreeLine: true,
      ));
    }
    if (row['type'] == 'PANI') {
      final date = DateTime.tryParse(row['date'] as String? ?? '');
      final personLedger = _isPersonWaterLedger(row);
      final minutes = (row['minutes'] as num?)?.toInt() ?? 0;
      final wellType = (row['wellType'] ?? '').toString();
      final directionLabel = row['direction'] == 'Diya' ? 'पानी दिया' : 'पानी लिया';
      final dateText = date == null ? '' : dateLabel(date);
      final details = <String>[];
      if (personLedger) {
        details.add('${row['direction'] == 'Diya' ? '+' : '−'}${formatMinutes(minutes)}');
        if (dateText.isNotEmpty) details.add(dateText);
      } else {
        details.add(formatMinutes(minutes));
        if (row['wetKyaris'] != null) {
          details.add('Bheegi: ${row['wetKyaris']} / ${row['totalKyarisSnapshot'] ?? '-'} · Baaki: ${row['remainingKyaris'] ?? '-'}');
        }
        if (row['season'] != null) details.add('${row['season']} ${row['year'] ?? ''}');
        if (date != null) details.add(timeLabel(date));
      }
      final noteText = cleanDisplayText(row['note']).trim();
      if (noteText.isNotEmpty) details.add(noteText);
      return Card(
        margin: const EdgeInsets.only(bottom: 9),
        child: ListTile(
          leading: const CircleAvatar(child: Icon(Icons.water_drop)),
          title: Text([
            (row['contact'] ?? 'Contact').toString(),
            if (personLedger && wellType == 'Solar') '☀️ सोलर कुआँ'
            else if (personLedger && wellType == 'Diesel') '⛽ डीजल कुआँ'
            else if (!personLedger && (row['source'] ?? '').toString().isNotEmpty) row['source'].toString(),
            if (personLedger) directionLabel else (row['direction'] ?? '').toString(),
            if (row['plotId'] != null) _plotLabel(row['plotId']),
          ].where((part) => part.isNotEmpty).join(' · ')),
          subtitle: Text(details.join('\n')),
          isThreeLine: true,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                tooltip: 'Share Pani hisab',
                onPressed: () => _sharePani(row),
                icon: const Icon(Icons.share_outlined),
              ),
              IconButton(
                tooltip: 'Delete Pani entry',
                icon: const Icon(Icons.delete_outline, color: Colors.red),
                onPressed: () => _deletePaniEntry(row),
              ),
            ],
          ),
        ),
      );
    }
    if (row['type'] == 'TRACTOR') {
      final due = DateTime.tryParse(row['dueDate'] as String? ?? '');
      final balance = _balance(row);
      final photos = _paths(row, 'itemPhotos', 'itemPhoto');
      return Card(
        margin: const EdgeInsets.only(bottom: 9),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const CircleAvatar(child: Icon(Icons.agriculture)),
              const SizedBox(width: 10),
              Expanded(child: Text((row['customerName'] ?? 'Customer').toString(),
                style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
              Text(balance <= 0 ? 'PAID' : (balance < _amount(row['totalAmount']) ? 'PARTIAL' : 'PENDING'),
                style: TextStyle(fontWeight: FontWeight.w800, color: balance <= 0 ? Colors.green : Colors.red)),
            ]),
            const SizedBox(height: 6),
            if (row['plotScope'] == 'KHET' || (row['plotScope'] == null && row['plotId'] == null && (row['plotIds'] as List? ?? const []).isEmpty))
              const Text('Field: पूरा खेत'),
            if (row['plotScope'] == 'SINGLE' && row['plotId'] != null)
              Text('Killa: ${_plotLabel(row['plotId'])}'),
            if (row['plotScope'] == 'MULTIPLE') ...[
              Text('Selected kille: ${(row['plotLabelsSnapshot'] as List? ?? const []).join(', ')}'),
            ],
            Text('Work: ${row['work'] ?? '-'}'),
            const SizedBox(height: 8),
            Wrap(spacing: 12, runSpacing: 6, children: [
              Text('Total ₹${_amount(row['totalAmount']).toStringAsFixed(0)}'),
              Text('Paid ₹${_amount(row['paidAmount']).toStringAsFixed(0)}', style: const TextStyle(color: Colors.green)),
              Text('Pending ₹${balance.toStringAsFixed(0)}', style: TextStyle(color: balance > 0 ? Colors.red : Colors.green, fontWeight: FontWeight.w800)),
            ]),
            if (due != null)
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Text('Due date: ${DateFormat('dd MMM yyyy').format(due)}',
                  style: TextStyle(
                    color: due.isBefore(DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day)) && balance > 0
                        ? Colors.red : Colors.black54,
                  )),
              ),
            if (photos.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Wrap(spacing: 6, children: photos.take(5).map((path) => InkWell(
                  onTap: () => _preview(path),
                  child: mediaThumbnail(path, size: 58),
                )).toList()),
              ),
            const Divider(height: 20),
            Wrap(spacing: 8, children: [
              OutlinedButton.icon(
                onPressed: () => _shareTractor(row),
                icon: const Icon(Icons.share_outlined),
                label: const Text('WhatsApp Bill'),
              ),
              FilledButton.tonalIcon(
                  onPressed: () => _recordTractorPayment(row),
                  icon: const Icon(Icons.payments_outlined),
                  label: const Text('Add Payment'),
                ),
            ]),
          ]),
        ),
      );
    }
    final date = DateTime.tryParse(row['date'] as String? ?? '');
    final photos = _paths(row, 'itemPhotos', 'itemPhoto') +
        _paths(row, 'billPhotos', 'billPhoto');
    final visiblePhotos = photos.toSet().toList();
    return Card(
      margin: const EdgeInsets.only(bottom: 9),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(row['title'] as String? ?? row['type'] as String,
                      style: const TextStyle(fontWeight: FontWeight.w700)),
                  if (row['plotId'] != null && _plotLabel(row['plotId']).isNotEmpty)
                    Text(_plotLabel(row['plotId']), style: const TextStyle(color: Colors.black54, fontSize: 12)),
                  if ((row['price'] ?? '').toString().isNotEmpty && row['price'] != 0) Text('₹${row['price']}'),
                  if (row['season'] != null || row['year'] != null)
                    Text('Season: ${row['season'] ?? ''} ${row['year'] ?? ''}', style: const TextStyle(fontSize: 12, color: Colors.black54)),
                  if (row['type'] == 'FASAL' && row['sowingDate'] != null)
                    Text('Beejne ki date: ${dateLabel(DateTime.parse(row['sowingDate'] as String))}'),
                  if (row['type'] == 'FASAL' && row['harvested'] == true && row['harvestDate'] != null)
                    Text('Fasal katne ki date: ${dateLabel(DateTime.parse(row['harvestDate'] as String))}', style: const TextStyle(color: Colors.green)),
                  if (row['type'] == 'FASAL' && row['harvested'] != true && row['plannedHarvestDate'] is String)
                    Text('Fasal katne ki planned date: ${dateLabel(DateTime.parse(row['plannedHarvestDate'] as String))}', style: const TextStyle(color: Colors.deepOrange)),
                  if (row['type'] == 'HARA_BEEJ')
                    Text('Kyari: ${row['kyariNumber'] ?? '-'}'),
                  if (row['type'] == 'DAWAI') ...[
                    if (row['medicineQuantity'] != null)
                      Text('${row['medicineQuantity']} ${row['medicineUnit'] ?? 'Packet'} × ₹${row['medicineUnitRate'] ?? 0} = ₹${row['medicineTotal'] ?? row['price'] ?? 0}'),
                    Text('Dawai: ${row['purpose'] ?? '-'}'),
                    Text('Us waqt fasal: ${row['cropAtUse'] ?? 'Not recorded'}'),
                    if (row['reminderDate'] is String)
                      Text('Reminder: ${DateFormat('dd MMM yyyy, hh:mm a').format(DateTime.parse(row['reminderDate'] as String))}', style: const TextStyle(color: Colors.deepOrange)),
                  ],
                  if ((row['note'] as String? ?? '').isNotEmpty) Text(cleanDisplayText(row['note'])),
                  if (date != null)
                    Text('${timeLabel(date)} · ${row['type']}',
                      style: const TextStyle(fontSize: 12, color: Colors.black54)),
                  if ((row['billPhoto'] as String? ?? '').isNotEmpty || (row['billPhotos'] as List? ?? []).isNotEmpty)
                    const Text('Bill photo attached', style: TextStyle(fontSize: 12)),
                  if (visiblePhotos.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 7),
                      child: Wrap(spacing: 6, runSpacing: 6, children: visiblePhotos.map((path) =>
                        InkWell(onTap: () => _preview(path), child: mediaThumbnail(path, size: 58)),
                      ).toList()),
                    ),
                ],
              ),
            ),
            if (row['type'] != 'FASAL')
              IconButton(tooltip: 'Share', onPressed: () => _shareKhet(row), icon: const Icon(Icons.share_outlined)),
          ],
        ),
      ),
    );
  }

  void _preview(String path) {
    Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(backgroundColor: Colors.black, foregroundColor: Colors.white),
        body: Center(child: InteractiveViewer(child: Image.file(File(path)))),
      ),
    ));
  }
}

Map<String,dynamic>? _cropCycleForDate(StorageBackupService storage,String plotId,DateTime date){
  final day=DateUtils.dateOnly(date);
  final crops=storage.records('khet').where((r){
    if(r['type']!='FASAL'||r['plotId']!=plotId)return false;
    final sow=DateTime.tryParse((r['sowingDate']??r['date']??'').toString());
    if(sow==null||DateUtils.dateOnly(sow).isAfter(day))return false;
    final harvest=DateTime.tryParse((r['harvestDate']??'').toString());
    final completed=r['harvested']==true||r['cropCycleStatus']=='COMPLETED';
    if(completed&&harvest==null)return false;
    return harvest==null||!day.isAfter(DateUtils.dateOnly(harvest));
  }).toList()..sort((a,b)=>(DateTime.tryParse((b['sowingDate']??b['date']??'').toString())??DateTime(0)).compareTo(DateTime.tryParse((a['sowingDate']??a['date']??'').toString())??DateTime(0)));
  if(crops.isEmpty)return null;
  final c=Map<String,dynamic>.from(crops.first);c['cropCycleId']=c['cropCycleId']??'legacy_${c['id']??plotId}';return c;
}

String formatMinutes(int minutes) {
  final hours = minutes ~/ 60;
  final remaining = minutes % 60;
  if (hours == 0) return '$remaining min';
  if (remaining == 0) return '$hours hr';
  return '$hours hr $remaining min';
}

String formatSignedMinutes(int minutes) {
  final sign = minutes > 0 ? '+' : minutes < 0 ? '-' : '';
  return '$sign${formatMinutes(minutes.abs())}';
}

class AddPaniScreen extends StatefulWidget {
  const AddPaniScreen({this.initialPlotId, super.key});
  final String? initialPlotId;

  @override
  State<AddPaniScreen> createState() => _AddPaniScreenState();
}

class _AddPaniScreenState extends State<AddPaniScreen> {
  final _storage = StorageBackupService.instance;
  final _minutes = TextEditingController();
  final _ownMinutes = TextEditingController();
  final _borrowedMinutes = TextEditingController();
  final _borrowedNaharMinutes = TextEditingController();
  final _borrowedKuaMinutes = TextEditingController();
  String _borrowedSource = 'Nahar';
  final _note = TextEditingController();
  String? _contactId;
  Map<String, int> _selectedPlots = {};
  String _source = 'Tubewell';
  String _wellType = 'Solar';
  String _settlementMode = 'MONEY';
  String _waterExchangeType = 'Kua';
  bool _borrowedWater = false;
  String _direction = 'Diya';
  String _season = 'Rabi';
  int _year = DateTime.now().year;
  DateTime _activityDate = DateTime.now();
  bool _saving = false;

  List<Map<String, dynamic>> get _contacts => _storage.records('contacts');

  @override
  void initState() {
    super.initState();
    if (widget.initialPlotId != null) {
      final plots = _storage.records('plots').where((p) => p['id'] == widget.initialPlotId);
      if (plots.isNotEmpty) {
        _selectedPlots[widget.initialPlotId!] = (plots.first['totalKyaris'] as num?)?.toInt() ?? 0;
      }
    }
    if (_contacts.isNotEmpty) _contactId = _contacts.first['id'] as String;
    _loadDefaultOwnDuration();
  }

  Future<void> _loadDefaultOwnDuration() async {
    final prefs = await SharedPreferences.getInstance();
    final start = (prefs.getInt('farm_water_turn_start_hour') ?? 12) * 60 +
        (prefs.getInt('farm_water_turn_start_minute') ?? 0);
    final end = (prefs.getInt('farm_water_turn_end_hour') ?? 13) * 60 +
        (prefs.getInt('farm_water_turn_end_minute') ?? 0);
    final duration = (end - start + 1440) % 1440;
    if (duration > 0 && _ownMinutes.text.trim().isEmpty) {
      _ownMinutes.text = duration.toString();
      if (mounted) setState(() {});
    }
  }

  @override
  void dispose() {
    _minutes.dispose();
    _ownMinutes.dispose();
    _borrowedMinutes.dispose();
    _borrowedNaharMinutes.dispose();
    _borrowedKuaMinutes.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickContact() async {
    try {
      final contact = await SavedContactService.pickAndSave(_storage);
      if (contact == null || !mounted) return;
      setState(() => _contactId = contact['id'].toString());
    } catch (error) {
      _error('Could not select phone contact: ' + error.toString());
    }
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _activityDate,
      firstDate: DateTime(now.year - 8),
      lastDate: DateTime(now.year + 8),
    );
    if (picked != null && mounted) {
      setState(() => _activityDate = picked);
      await FutureDateReminderPrompt.check(
        context,
        date: picked,
        taskTitle: 'Khet mein pani dena',
        details: _note.text.trim(),
      );
    }
  }

  void _error(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  String? _activeCropCycleId(String plotId, DateTime onDate) {
    final activityDay = DateUtils.dateOnly(onDate);
    final crops = _storage.records('khet').where((row) {
      if (row['type'] != 'FASAL' || row['plotId'] != plotId) {
        return false;
      }
      final sowingDate = DateTime.tryParse(
        (row['sowingDate'] ?? row['date'] ?? '').toString(),
      );
      if (sowingDate == null || DateUtils.dateOnly(sowingDate).isAfter(activityDay)) {
        return false;
      }
      final harvestDate = DateTime.tryParse((row['harvestDate'] ?? '').toString());
      final completed = row['harvested'] == true || row['cropCycleStatus'] == 'COMPLETED';
      if (completed && harvestDate == null) return false;
      return harvestDate == null ||
          !activityDay.isAfter(DateUtils.dateOnly(harvestDate));
    }).toList();
    crops.sort((a, b) {
      final aDate = DateTime.tryParse((a['sowingDate'] ?? a['date'] ?? '').toString()) ?? DateTime(0);
      final bDate = DateTime.tryParse((b['sowingDate'] ?? b['date'] ?? '').toString()) ?? DateTime(0);
      return bDate.compareTo(aDate);
    });
    if (crops.isEmpty) return null;
    final crop = crops.first;
    final cycleId = crop['cropCycleId']?.toString();
    // Older crop entries did not have a cycle ID. A stable fallback keeps
    // their history separate without rewriting the user's existing records.
    return cycleId != null && cycleId.isNotEmpty
        ? cycleId
        : 'legacy_${crop['id'] ?? plotId}';
  }

  Future<void> _save() async {
    if (_saving) return;
    final plotMode = widget.initialPlotId != null;
    final ownMinutes = int.tryParse(_ownMinutes.text.trim()) ?? 0;
    final borrowedMinutes = _borrowedSource == 'Nahar'
        ? (int.tryParse(_borrowedNaharMinutes.text.trim()) ?? 0)
        : _borrowedSource == 'Kua'
            ? (int.tryParse(_borrowedKuaMinutes.text.trim()) ?? 0)
            : (int.tryParse(_borrowedNaharMinutes.text.trim()) ?? 0) + (int.tryParse(_borrowedKuaMinutes.text.trim()) ?? 0);
    final minutes = plotMode
        ? ownMinutes + (_borrowedWater ? borrowedMinutes : 0)
        : (int.tryParse(_minutes.text.trim()) ?? 0);

    if (minutes <= 0) {
      _error('पानी के सही मिनट भरें');
      return;
    }
    if (!plotMode && _contactId == null) {
      _error('पहले व्यक्ति का संपर्क चुनें');
      return;
    }
    final selectedPlotEntries = _selectedPlots.entries.toList();
    var totalSelectedKyaris = 0;
    if (plotMode) {
      if (selectedPlotEntries.isEmpty) {
        _error('Kam se kam ek killa select karein');
        return;
      }
      for (final entry in selectedPlotEntries) {
        final matches = _storage.records('plots').where((plot) => plot['id'] == entry.key);
        if (matches.isEmpty) {
          _error('Selected killa nahi mila. Dobara select karein.');
          return;
        }
        final total = (matches.first['totalKyaris'] as num?)?.toInt() ?? 0;
        if (total <= 0 || entry.value <= 0 || entry.value > total) {
          _error('Har selected kille ki total kyari Map Edit mein set karein aur valid kyari count chunein.');
          return;
        }
        totalSelectedKyaris += entry.value;
      }
      if (_borrowedWater && borrowedMinutes <= 0) {
        _error('Extra pani ke minutes enter karein');
        return;
      }
      if (_borrowedWater && _contactId == null) {
        _error('Pani kis se liya, contact select karein');
        return;
      }
    }

    setState(() => _saving = true);
    try {
      final now = DateTime.now();
      final contact = _contactId == null
          ? null
          : _contacts.firstWhere((item) => item['id'] == _contactId);
      final entryDate = DateTime(
        _activityDate.year,
        _activityDate.month,
        _activityDate.day,
        now.hour,
        now.minute,
      );
      final batchId = now.microsecondsSinceEpoch.toString();
      final baseRecord = <String, dynamic>{
        'id': batchId,
        'batchId': batchId,
        'type': 'PANI',
        'contactId': _contactId,
        'contact': contact?['name'],
        'contactPhone': contact?['phone'],
        'direction': plotMode
            ? (_borrowedWater ? 'Apni baari + Liya' : 'Apni baari')
            : _direction,
        'minutes': minutes,
        'note': _note.text.trim(),
        'date': entryDate.toIso8601String(),
        'borrowedSource': plotMode ? (_borrowedWater ? _borrowedSource : null) : (_direction == 'Liya' ? _wellType : null),
        'borrowedNaharMinutes': plotMode && _borrowedWater ? (int.tryParse(_borrowedNaharMinutes.text.trim()) ?? 0) : (!plotMode && _direction == 'Liya' && _wellType.toLowerCase().contains('nahar') ? minutes : 0),
        'borrowedKuaMinutes': plotMode && _borrowedWater ? (int.tryParse(_borrowedKuaMinutes.text.trim()) ?? 0) : (!plotMode && _direction == 'Liya' && !_wellType.toLowerCase().contains('nahar') ? minutes : 0),
        'borrowedMinutes': plotMode ? 0 : (_direction == 'Liya' ? minutes : 0),
        'waterPaymentPending': plotMode ? _borrowedWater : _direction == 'Liya',
        'waterPaymentStatus': (plotMode ? _borrowedWater : _direction == 'Liya') ? 'PENDING' : null,
        'waterPaymentNote': '',
      };

      if (plotMode) {
        final allPlotIds = selectedPlotEntries.map((entry) => entry.key).toList();
        var allocatedOwnMinutes = 0;
        var allocatedBorrowedMinutes = 0;
        for (var index = 0; index < selectedPlotEntries.length; index++) {
          final entry = selectedPlotEntries[index];
          final plotMatches = _storage.records('plots').where((plot) => plot['id'] == entry.key).toList();
          final totalKyaris = (plotMatches.first['totalKyaris'] as num?)?.toInt() ?? 0;
          final isLast = index == selectedPlotEntries.length - 1;
          final plotOwnMinutes = isLast
              ? ownMinutes - allocatedOwnMinutes
              : (ownMinutes * entry.value ~/ totalSelectedKyaris);
          final plotBorrowedMinutes = _borrowedWater
              ? (isLast
                  ? borrowedMinutes - allocatedBorrowedMinutes
                  : (borrowedMinutes * entry.value ~/ totalSelectedKyaris))
              : 0;
          allocatedOwnMinutes += plotOwnMinutes;
          allocatedBorrowedMinutes += plotBorrowedMinutes;
          final plotRecord = Map<String, dynamic>.from(baseRecord)
            ..['id'] = '${batchId}_$index'
            ..['plotId'] = entry.key
            ..['plotIds'] = allPlotIds
            ..['selectedPlotCount'] = selectedPlotEntries.length
            ..['source'] = _source
            ..['ownMinutes'] = plotOwnMinutes
            ..['borrowedMinutes'] = plotBorrowedMinutes
            ..['borrowedWater'] = _borrowedWater
            ..['borrowedContact'] = (_borrowedWater && contact != null) ? contact['name'] : null
            ..['borrowedContactId'] = _borrowedWater ? _contactId : null
            ..['minutes'] = plotOwnMinutes + plotBorrowedMinutes
            ..['wetKyaris'] = entry.value
            ..['kyariCount'] = entry.value
            ..['totalKyarisSnapshot'] = totalKyaris
            ..['remainingKyaris'] = (totalKyaris - entry.value).clamp(0, totalKyaris)
            ..['fullKilla'] = entry.value == totalKyaris
            ..['season'] = _season
            ..['year'] = _year
            ..['cropCycleId'] = _activeCropCycleId(entry.key, entryDate);
          await _storage.addRecord('khet', plotRecord);
        }
      } else {
        baseRecord.addAll({
          'ledgerMode': 'PERSON',
          'wellType': _wellType,
          'settlementMode': _settlementMode,
          'waterExchangeType': _settlementMode == 'WATER' ? _waterExchangeType : null,
        });
        await _storage.addRecord('khet', baseRecord);
      }
      if (mounted) Navigator.pop(context);
    } catch (error) {
      _error('Could not save Pani hisab: ' + error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final contacts = _contacts;
    final selected = contacts.where((item) => item['id'] == _contactId).toList();
    final naharPreview = int.tryParse(_borrowedNaharMinutes.text.trim()) ?? 0;
    final kuaPreview = int.tryParse(_borrowedKuaMinutes.text.trim()) ?? 0;
    final _previewBorrowedMinutes = _borrowedSource == 'Nahar' ? naharPreview : _borrowedSource == 'Kua' ? kuaPreview : naharPreview + kuaPreview;
    return Scaffold(
      appBar: AppBar(title: const Text('Add Pani Hisab')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (widget.initialPlotId == null || _borrowedWater) ...[
          OutlinedButton.icon(
            onPressed: _pickContact,
            icon: const Icon(Icons.contacts_outlined),
            label: Text(selected.isEmpty ? 'Pick from Phone Contacts' : selected.first['name'].toString() + ' · ' + (selected.first['phone'] ?? '').toString()),
          ),
          const SizedBox(height: 12),
          if (contacts.isNotEmpty)
            DropdownButtonFormField<String>(
              initialValue: _contactId,
              decoration: const InputDecoration(labelText: 'Saved contact'),
              items: contacts.map((item) => DropdownMenuItem(
                value: item['id'] as String,
                child: Text(item['name'].toString() + (item['phone'] == null ? '' : ' · ' + item['phone'].toString())),
              )).toList(),
              onChanged: (value) => setState(() => _contactId = value),
            ),
          const SizedBox(height: 12),
          ],
          if (widget.initialPlotId != null) ...[
            KhetMultiPlotSelector(
              initialSelection: _selectedPlots,
              onChanged: (value) => setState(() {
                _selectedPlots = value;
              }),
            ),
            const SizedBox(height: 8),
            const Text('Har kille mein Full Killa ya Partial kyari alag select karein. Pani ke total minutes kyari ke anupat mein bantenge.',
                style: TextStyle(color: Colors.black54, fontSize: 12)),
            const SizedBox(height: 12),
            SeasonYearFields(
              season: _season,
              year: _year,
              onSeasonChanged: (value) => setState(() => _season = value),
              onYearChanged: (value) => setState(() => _year = value),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.calendar_month_outlined),
              label: Text('Paani date: ' + DateFormat('dd MMM yyyy').format(_activityDate)),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _source,
              decoration: const InputDecoration(labelText: 'Pani Source'),
              items: ['Tubewell', 'Nahar', 'Mix'].map((item) => DropdownMenuItem(value: item, child: Text(item))).toList(),
              onChanged: (value) => setState(() => _source = value ?? _source),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<bool>(
              initialValue: _borrowedWater,
              decoration: const InputDecoration(labelText: 'Pani ki baari'),
              items: const [
                DropdownMenuItem(value: false, child: Text('Apni baari ka pani')),
                DropdownMenuItem(value: true, child: Text('Apni baari + kisi se extra pani')),
              ],
              onChanged: (value) => setState(() { _borrowedWater = value ?? false; if (!_borrowedWater) _contactId = null; }),
            ),
            const SizedBox(height: 12),
            TextField(controller: _ownMinutes, keyboardType: TextInputType.number,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Apni baari ke minutes (optional)')),
            if (_borrowedWater) ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _borrowedSource,
                decoration: const InputDecoration(labelText: 'Extra pani kahan se liya?'),
                items: const [
                  DropdownMenuItem(value: 'Nahar', child: Text('Nahar')),
                  DropdownMenuItem(value: 'Kua', child: Text('Kua')),
                  DropdownMenuItem(value: 'Mix', child: Text('Nahar + Kua (Mix)')),
                ],
                onChanged: (value) => setState(() => _borrowedSource = value ?? _borrowedSource),
              ),
              if (_borrowedSource == 'Nahar' || _borrowedSource == 'Mix')
                TextField(controller: _borrowedNaharMinutes, keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Nahar se liye minutes (required)')),
              if (_borrowedSource == 'Kua' || _borrowedSource == 'Mix')
                TextField(controller: _borrowedKuaMinutes, keyboardType: TextInputType.number,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Kua se liye minutes (required)')),
            ],
            const SizedBox(height: 8),
            Text('Total: ' + formatMinutes((int.tryParse(_ownMinutes.text.trim()) ?? 0) + (_borrowedWater ? _previewBorrowedMinutes : 0))),
          ] else ...[
            DropdownButtonFormField<String>(
              initialValue: _settlementMode,
              decoration: const InputDecoration(labelText: 'हिसाब किस तरह होगा?'),
              items: const [
                DropdownMenuItem(value: 'MONEY', child: Text('💰 पैसों में हिसाब')),
                DropdownMenuItem(value: 'WATER', child: Text('💧 पैसे की बात नहीं — बदले में पानी')),
              ],
              onChanged: (value) => setState(() => _settlementMode = value ?? _settlementMode),
            ),
            const SizedBox(height: 12),
            if (_settlementMode == 'WATER')
              DropdownButtonFormField<String>(
                initialValue: _waterExchangeType,
                decoration: const InputDecoration(labelText: 'बदले में कौन सा पानी लेना/देना है?'),
                items: const [
                  DropdownMenuItem(value: 'Kua', child: Text('कुएँ का पानी')),
                  DropdownMenuItem(value: 'Nahar', child: Text('नहर का पानी')),
                ],
                onChanged: (value) => setState(() => _waterExchangeType = value ?? _waterExchangeType),
              ),
            if (_settlementMode == 'WATER') const SizedBox(height: 12),
            if (_settlementMode == 'MONEY') DropdownButtonFormField<String>(
              initialValue: _wellType,
              decoration: const InputDecoration(labelText: 'किस कुएँ से पानी दिया/लिया?'),
              items: const [
                DropdownMenuItem(value: 'Solar', child: Text('☀️ सोलर कुआँ')),
                DropdownMenuItem(value: 'Diesel', child: Text('⛽ डीजल कुआँ')),
              ],
              onChanged: (value) => setState(() => _wellType = value ?? _wellType),
            ),
            if (_settlementMode == 'MONEY') const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: _direction,
              decoration: const InputDecoration(labelText: 'व्यक्ति के साथ पानी का हिसाब'),
              items: const [
                DropdownMenuItem(value: 'Diya', child: Text('व्यक्ति को पानी दिया (+)')),
                DropdownMenuItem(value: 'Liya', child: Text('व्यक्ति से पानी लिया (−)')),
              ],
              onChanged: (value) => setState(() => _direction = value ?? _direction),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _minutes,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: 'कितने मिनट पानी दिया/लिया?',
                helperText: 'समय: ' + formatMinutes(int.tryParse(_minutes.text) ?? 0),
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _pickDate,
              icon: const Icon(Icons.calendar_month_outlined),
              label: Text('पानी की तारीख: ' + DateFormat('dd MMM yyyy').format(_activityDate)),
            ),
          ],
          VoiceDictationField(
            controller: _note,
            label: 'Note (jaise: shaam ko uski baari ke baad)',
          ),
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save Pani Hisab'),
          ),
        ],
      ),
    );
  }
}

class AddKhetItemScreen extends StatefulWidget {
  const AddKhetItemScreen({
    required this.type,
    this.initialPlotId,
    this.initialSeason,
    this.initialYear,
    super.key,
  });
  final String type;
  final String? initialPlotId;
  final String? initialSeason;
  final int? initialYear;

  @override
  State<AddKhetItemScreen> createState() => _AddKhetItemScreenState();
}

class _AddKhetItemScreenState extends State<AddKhetItemScreen> {
  final _storage = StorageBackupService.instance;
  final _picker = ImagePicker();
  final _title = TextEditingController();
  final _price = TextEditingController();
  final _medicineQuantity = TextEditingController(text: '1');
  final _medicineRate = TextEditingController();
  String _medicineUnit = 'Packet';
  final _note = TextEditingController();
  final _kyariNumber = TextEditingController();
  final List<String> _itemPhotos = [];
  final List<String> _billPhotos = [];
  String? _plotId;
  Map<String, int> _selectedPlots = {};
  String _season = 'Rabi';
  int _year = DateTime.now().year;
  String _purpose = 'Herbicide (ghas khatam karne wali)';
  String _fertilizerKind = 'DAP';
  bool _khalaOnly = false;
  final _areaController = TextEditingController();
  DateTime _activityDate = DateTime.now();
  DateTime? _harvestDate;
  bool _harvested = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _plotId = widget.initialPlotId;
    if (widget.initialSeason != null) _season = widget.initialSeason!;
    if (widget.initialYear != null) _year = widget.initialYear!;
    if (widget.initialPlotId != null) {
      final plots = _storage.records('plots').where((p) => p['id'] == widget.initialPlotId);
      if (plots.isNotEmpty) {
        _selectedPlots[widget.initialPlotId!] = (plots.first['totalKyaris'] as num?)?.toInt() ?? 0;
      }
    }
  }

  bool get _needsFarmDetails => ['FASAL', 'HARA_BEEJ', 'KHAD'].contains(widget.type);
  String get _dateLabel => widget.type == 'FASAL' || widget.type == 'HARA_BEEJ'
      ? 'Beejne ki date' : widget.type == 'KHAD' ? 'Khaad dalne ki date' : 'Dawai dalne ki date';

  Map<String, dynamic>? _currentCropFor(String? plotId) {
    if (plotId == null) return null;
    final applicationDay = DateUtils.dateOnly(_activityDate);
    DateTime? sowingDate(Map<String, dynamic> row) =>
        DateTime.tryParse((row['sowingDate'] ?? row['date'] ?? '').toString());

    final crops = _storage.records('khet').where((row) {
      if (row['type'] != 'FASAL' || row['plotId'] != plotId) {
        return false;
      }
      final sowing = sowingDate(row);
      if (sowing == null || DateUtils.dateOnly(sowing).isAfter(applicationDay)) {
        return false;
      }
      final harvest = DateTime.tryParse((row['harvestDate'] ?? '').toString());
      final completed = row['harvested'] == true || row['cropCycleStatus'] == 'COMPLETED';
      if (completed && harvest == null) return false;
      return harvest == null ||
          !applicationDay.isAfter(DateUtils.dateOnly(harvest));
    }).toList()
      ..sort((a, b) => (sowingDate(b) ?? DateTime(0))
          .compareTo(sowingDate(a) ?? DateTime(0)));
    if (crops.isEmpty) return null;
    final crop = Map<String, dynamic>.from(crops.first);
    final id = crop['cropCycleId']?.toString();
    crop['cropCycleId'] = id != null && id.isNotEmpty
        ? id
        : 'legacy_${crop['id'] ?? plotId}';
    return crop;
  }

  @override
  void dispose() {
    _title.dispose();
    _price.dispose();
    _medicineQuantity.dispose();
    _medicineRate.dispose();
    _note.dispose();
    _kyariNumber.dispose();
    _areaController.dispose();
    super.dispose();
  }

  Future<void> _pickHarvestDate() async {
    final now = DateTime.now();
    final initial = _harvestDate ?? now;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: DateTime(now.year - 8),
      lastDate: DateTime(now.year + 8),
    );
    if (picked != null && mounted) {
      final futureHarvest = DateUtils.dateOnly(picked).isAfter(
        DateUtils.dateOnly(now),
      );
      setState(() {
        _harvestDate = picked;
        _harvested = !futureHarvest;
      });
      await FutureDateReminderPrompt.check(
        context,
        date: picked,
        taskTitle: 'Fasal katni - ${_title.text.trim()}',
      );
    }
  }

  Future<void> _pickActivityDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _activityDate,
      firstDate: DateTime(now.year - 8),
      lastDate: DateTime(now.year + 8),
    );
    if (picked != null && mounted) {
      setState(() => _activityDate = picked);
      await FutureDateReminderPrompt.check(
        context,
        date: picked,
        taskTitle: '${_dateLabel} - ${_title.text.trim()}',
        details: _note.text.trim(),
      );
    }
  }

  Future<void> _pickPhotos(bool bill, ImageSource source) async {
    try {
      final images = source == ImageSource.gallery
          ? await _picker.pickMultiImage(imageQuality: 88)
          : [if (await _picker.pickImage(source: source, imageQuality: 88) case final image?) image];
      final target = bill ? _billPhotos : _itemPhotos;
      for (final image in images) {
        final path = await _storage.keepFile(image.path, folder: 'KhetPhotos');
        if (!target.contains(path)) target.add(path);
      }
      if (mounted) setState(() {});
    } catch (error) {
      _error('Could not save photos: ' + error.toString());
    }
  }

  Future<void> _pickBillFiles() async {
    try {
      final result = await FilePicker.platform.pickFiles(type: FileType.image, allowMultiple: true);
      for (final item in result?.files ?? const []) {
        final path = item.path;
        if (path != null) {
          final saved = await _storage.keepFile(path, folder: 'KhetPhotos');
          if (!_billPhotos.contains(saved)) _billPhotos.add(saved);
        }
      }
      if (mounted) setState(() {});
    } catch (error) {
      _error('Could not save bill images: ' + error.toString());
    }
  }

  void _error(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _save() async {
    if (_saving) return;
    final title = _title.text.trim();
    final medicineQuantity = double.tryParse(_medicineQuantity.text.trim()) ?? 0;
    final medicineRate = double.tryParse(_medicineRate.text.trim()) ?? 0;
    final medicineTotal = medicineQuantity * medicineRate;
    final price = widget.type == 'DAWAI' ? medicineTotal : (double.tryParse(_price.text.trim()) ?? 0);
    if (_saving) return;
    if (title.isEmpty) {
      _error(widget.type == 'FASAL' ? 'Fasal ka naam likhein' : widget.type == 'DAWAI' ? 'Dawai ka naam likhein' : widget.type == 'KHAD' ? 'Khaad ka naam likhein' : 'Naam likhein');
      return;
    }
    if (widget.type == 'DAWAI' && (medicineQuantity <= 0 || medicineRate <= 0)) {
      _error('Dawai ki quantity aur per packet/bag rate sahi bharein');
      return;
    }
    if (widget.type == 'DAWAI' && !_khalaOnly && _plotId == null) {
      _error('Killa select karein');
      return;
    }
    if (_needsFarmDetails && _selectedPlots.isEmpty) {
      _error('Kam se kam ek killa select karein');
      return;
    }
    var totalSelectedKyaris = 0;
    var hasPartialKyariSelection = false;
    if (_needsFarmDetails) {
      for (final entry in _selectedPlots.entries) {
        final matches = _storage.records('plots').where((plot) => plot['id'] == entry.key);
        if (matches.isEmpty) {
          _error('Selected killa nahi mila. Dobara select karein.');
          return;
        }
        final total = (matches.first['totalKyaris'] as num?)?.toInt() ?? 0;
        if (total <= 0 || entry.value <= 0 || entry.value > total) {
          _error('Har selected kille ki total kyari Map Edit mein set karein aur valid kyari count chunein.');
          return;
        }
        totalSelectedKyaris += entry.value;
        if (entry.value < total) hasPartialKyariSelection = true;
      }
    }
    if (widget.type == 'HARA_BEEJ' && hasPartialKyariSelection && _kyariNumber.text.trim().isEmpty) {
      _error('Partial killa ke liye kyari number/name likhein');
      return;
    }

    setState(() => _saving = true);
    final now = DateTime.now();
    final activityDate = DateTime(
      _activityDate.year, _activityDate.month, _activityDate.day, now.hour, now.minute);
    final batchId = now.microsecondsSinceEpoch.toString();
    final plotEntries = _needsFarmDetails ? _selectedPlots.entries.toList() : <MapEntry<String, int>>[];
    final count = _needsFarmDetails ? plotEntries.length : 1;
    var allocatedPrice = 0.0;

    try {
      for (var index = 0; index < count; index++) {
        final plotEntry = _needsFarmDetails ? plotEntries[index] : null;
        final plotId = plotEntry?.key ?? _plotId;
        final kyariCount = plotEntry?.value ?? 0;
        final plotMatches = plotId == null
            ? <Map<String, dynamic>>[]
            : _storage.records('plots').where((plot) => plot['id'] == plotId).toList();
        final totalKyaris = plotMatches.isEmpty
            ? 0
            : (plotMatches.first['totalKyaris'] as num?)?.toInt() ?? 0;
        final currentCrop = widget.type == 'DAWAI' || widget.type == 'KHAD' ? _currentCropFor(plotId) : null;
        final plotPrice = _needsFarmDetails
            ? (index == count - 1
                ? price - allocatedPrice
                : price * kyariCount / totalSelectedKyaris)
            : price;
        allocatedPrice += plotPrice;
        final record = <String, dynamic>{
          'id': '${batchId}_$index',
          'batchId': batchId,
          'selectedPlotCount': _needsFarmDetails ? plotEntries.length : 0,
          'type': widget.type,
          'plotId': plotId,
          'title': title,
          'price': plotPrice,
          'note': _note.text.trim(),
          'itemPhoto': _itemPhotos.isEmpty ? null : _itemPhotos.first,
          'itemPhotos': _itemPhotos,
          'billPhoto': _billPhotos.isEmpty ? null : _billPhotos.first,
          'billPhotos': _billPhotos,
          'date': activityDate.toIso8601String(),
        };

        if (_needsFarmDetails) {
          record.addAll({
            'season': _season,
            'year': _year,
            'activityDate': activityDate.toIso8601String(),
            'kyariCount': kyariCount,
            'totalKyarisSnapshot': totalKyaris,
            'fullKilla': kyariCount == totalKyaris,
          });
        }
        if (widget.type == 'KHAD') {
          if (currentCrop != null) record['cropCycleId'] = currentCrop['cropCycleId'];
          record['purpose'] = _fertilizerKind;
          record['fertilizerType'] = _fertilizerKind;
          record['cropAtUse'] = currentCrop == null ? 'Fasal record nahi hai' : (currentCrop['cropName'] ?? currentCrop['title'] ?? 'Fasal').toString();
          record['applicationDate'] = activityDate.toIso8601String();
        }
        if (widget.type == 'FASAL') {
          final cycleId = 'cycle_${plotId ?? 'unknown'}_${batchId}_$index';
          record['cropName'] = title;
          record['cropCycleId'] = cycleId;
          record['cropCycleStatus'] = _harvested ? 'COMPLETED' : 'ACTIVE';
          record['sowingDate'] = activityDate.toIso8601String();
          record['harvested'] = _harvested;
          record['harvestDate'] = _harvested ? (_harvestDate ?? DateTime.now()).toIso8601String() : null;
          record['plannedHarvestDate'] = !_harvested && _harvestDate != null ? _harvestDate!.toIso8601String() : null;
        }
        if (widget.type == 'HARA_BEEJ') {
          record['seedName'] = title;
          record['kyariNumber'] = _kyariNumber.text.trim();
          record['sowingDate'] = activityDate.toIso8601String();
        }
        if (widget.type == 'DAWAI') {
          record['medicineQuantity'] = medicineQuantity;
          record['medicineUnit'] = _medicineUnit;
          record['medicineUnitRate'] = medicineRate;
          record['medicineTotal'] = medicineTotal;
          if (currentCrop != null) record['cropCycleId'] = currentCrop['cropCycleId'];
          record['purpose'] = _purpose;
          record['applicationArea'] = _khalaOnly ? (_areaController.text.trim().isEmpty ? 'Khala / kacha nala' : _areaController.text.trim()) : 'Khet';
          record['cropAtUse'] = currentCrop == null
              ? 'Fasal record nahi hai'
              : (currentCrop['cropName'] ?? currentCrop['title'] ?? 'Fasal').toString();
          record['applicationDate'] = activityDate.toIso8601String();
        }
        await _storage.addRecord('khet', record);
      }

      if (mounted) {
        Navigator.pop(context);
      }
    } catch (error) {
      _error('Could not save Khet entry: ' + error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _photoButtons(String label, bool bill) {
    final paths = bill ? _billPhotos : _itemPhotos;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.w600)),
        Wrap(spacing: 8, children: [
          TextButton.icon(onPressed: () => _pickPhotos(bill, ImageSource.camera),
            icon: const Icon(Icons.camera_alt_outlined), label: const Text('Camera')),
          TextButton.icon(onPressed: bill ? _pickBillFiles : () => _pickPhotos(bill, ImageSource.gallery),
            icon: const Icon(Icons.photo_library_outlined), label: const Text('Add multiple photos')),
        ]),
        if (paths.isNotEmpty)
          Wrap(spacing: 6, runSpacing: 6, children: paths.map((path) => Stack(
            alignment: Alignment.topRight,
            children: [
              mediaThumbnail(path, size: 76),
              IconButton(
                visualDensity: VisualDensity.compact,
                onPressed: () => setState(() => paths.remove(path)),
                icon: const Icon(Icons.cancel, color: Colors.red),
              ),
            ],
          )).toList()),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final farmPlot = _needsFarmDetails;
    final titleLabel = widget.type == 'FASAL' ? 'Fasal ka naam'
      : widget.type == 'HARA_BEEJ' ? 'Hara beej / chara ka naam'
      : widget.type == 'DAWAI' ? 'Dawai ka naam' : widget.type == 'KHAD' ? 'Khaad ka naam' : 'Title / Name';
    return Scaffold(
      appBar: AppBar(title: Text('Add ' + widget.type.replaceAll('_', ' '))),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _title,
            decoration: InputDecoration(labelText: titleLabel),
            textCapitalization: TextCapitalization.words,
          ),
          const SizedBox(height: 12),
          if (farmPlot)
            KhetMultiPlotSelector(
              initialSelection: _selectedPlots,
              onChanged: (value) => setState(() {
                _selectedPlots = value;
                _plotId = value.isEmpty ? null : value.keys.first;
              }),
            )
          else if (!(widget.type == 'DAWAI' && _khalaOnly))
            KhetPlotDropdown(selectedId: _plotId, onChanged: (value) => setState(() => _plotId = value)),

          if (farmPlot) ...[
            const SizedBox(height: 8),
            if (widget.type == 'DAWAI')
              Card(
                child: ListTile(
                  leading: const Icon(Icons.grass_outlined),
                  title: const Text('Is kille mein abhi kaunsi fasal hai?'),
                  subtitle: Text(
                    _selectedPlots.keys.map((id) {
                      final plot = _storage.records('plots').firstWhere((p) => p['id'] == id);
                      final crop = _currentCropFor(id);
                      final cropName = crop == null ? 'Fasal record nahi hai' :
                          (crop['cropName'] ?? crop['title'] ?? 'Fasal').toString();
                      return '${plotLabel(plot)}: $cropName';
                    }).join('\n'),
                  ),
                ),
              ),
            if (widget.type == 'HARA_BEEJ') ...[
              const SizedBox(height: 12),
              TextField(
                controller: _kyariNumber,
                decoration: const InputDecoration(labelText: 'Kaunsi kyari? (number / naam)'),
              ),
            ],
            if (widget.type == 'DAWAI') ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _purpose,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Dawai ka kaam'),
                items: const [
                  DropdownMenuItem(value: 'Herbicide (ghas khatam karne wali)', child: Text('Ghas khatam karne wali')),
                  DropdownMenuItem(value: 'Insecticide (keede ki dawa)', child: Text('Keede ki dawa')),
                  DropdownMenuItem(value: 'Fungicide (fungus ki dawa)', child: Text('Fungus ki dawa')),
                  DropdownMenuItem(value: 'Other spray', child: Text('Other spray')),
                ],
                onChanged: (value) => setState(() => _purpose = value ?? _purpose),
              ),
            ],
            if (widget.type == 'KHAD') ...[
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _fertilizerKind,
                decoration: const InputDecoration(labelText: 'Khaad ka type'),
                items: const [
                  DropdownMenuItem(value: 'DAP', child: Text('DAP')),
                  DropdownMenuItem(value: 'Urea', child: Text('Urea')),
                  DropdownMenuItem(value: 'Potash', child: Text('Potash')),
                  DropdownMenuItem(value: 'Other fertilizer', child: Text('Other khaad')),
                ],
                onChanged: (value) => setState(() => _fertilizerKind = value ?? _fertilizerKind),
              ),
            ],
            const SizedBox(height: 12),
            SeasonYearFields(
              season: _season,
              year: _year,
              onSeasonChanged: (value) => setState(() => _season = value),
              onYearChanged: (value) => setState(() => _year = value),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _pickActivityDate,
              icon: const Icon(Icons.calendar_month_outlined),
              label: Text(_dateLabel + ': ' + DateFormat('dd MMM yyyy').format(_activityDate)),
            ),
            if (widget.type == 'FASAL') ...[
              const SizedBox(height: 10),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Fasal kat gayi hai'),
                subtitle: const Text('Katayi ke baad record history mein rahega, agali fasal add kar sakenge'),
                value: _harvested,
                onChanged: (value) => setState(() {
                  _harvested = value;
                  if (!value) _harvestDate = null;
                  else _harvestDate ??= DateTime.now();
                }),
              ),
              OutlinedButton.icon(
                onPressed: _pickHarvestDate,
                icon: const Icon(Icons.event_available_outlined),
                label: Text(
                  _harvestDate == null
                      ? 'Fasal katne ki date / planned date chunein'
                      : (_harvested ? 'Fasal katne ki date: ' : 'Planned fasal katne ki date: ') +
                          DateFormat('dd MMM yyyy').format(_harvestDate!),
                ),
              ),
            ],
          ],
          const SizedBox(height: 12),
          if (widget.type == 'DAWAI') ...[
            const Text('Dawai ki kharid', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: TextField(
                controller: _medicineQuantity,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                onChanged: (_) => setState(() {}),
                decoration: const InputDecoration(labelText: 'Quantity (kitne packet/bag)'),
              )),
              const SizedBox(width: 10),
              Expanded(child: DropdownButtonFormField<String>(
                initialValue: _medicineUnit,
                decoration: const InputDecoration(labelText: 'Unit'),
                items: const ['Packet', 'Bottle', 'Bag', 'कट्टा', 'Kg', 'Litre', 'Piece']
                    .map((unit) => DropdownMenuItem(value: unit, child: Text(unit))).toList(),
                onChanged: (value) => setState(() => _medicineUnit = value ?? _medicineUnit),
              )),
            ]),
            const SizedBox(height: 8),
            TextField(
              controller: _medicineRate,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(labelText: 'Ek packet / bag ka rate (₹)'),
            ),
            const SizedBox(height: 8),
            Card(
              child: ListTile(
                leading: const Icon(Icons.calculate_outlined),
                title: Text('Total dawai kharcha: ₹${((double.tryParse(_medicineQuantity.text.trim()) ?? 0) * (double.tryParse(_medicineRate.text.trim()) ?? 0)).toStringAsFixed(2)}'),
                subtitle: Text('${_medicineQuantity.text.isEmpty ? '0' : _medicineQuantity.text} $_medicineUnit × ₹${(double.tryParse(_medicineRate.text.trim()) ?? 0).toStringAsFixed(2)}'),
              ),
            ),
          ] else TextField(
            controller: _price,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(
              labelText: widget.type == 'KHAD' ? 'Khaad ka kharcha (₹)' : 'Price / kharcha (₹)',
            ),
          ),
          const SizedBox(height: 12),
          VoiceDictationField(
            controller: _note,
            label: 'Note',
          ),
          const SizedBox(height: 18),
          _photoButtons('Item Photos', false),
          const SizedBox(height: 12),
          _photoButtons('Bill Photos', true),
          const SizedBox(height: 22),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save ' + widget.type.replaceAll('_', ' ')),
          ),
        ],
      ),
    );
  }
}

class AddKuaHisabScreen extends StatefulWidget {
  const AddKuaHisabScreen({super.key});
  @override
  State<AddKuaHisabScreen> createState() => _AddKuaHisabScreenState();
}

class _AddKuaHisabScreenState extends State<AddKuaHisabScreen> {
  final _storage = StorageBackupService.instance;
  final _oneMinutes = TextEditingController();
  final _solar = TextEditingController();
  final _diesel = TextEditingController();
  final _cash = TextEditingController(text: '0');
  final _paid = TextEditingController(text: '0');
  final _note = TextEditingController();
  String _person = '';
  String? _kuaContactId;
  final _manualPerson = TextEditingController();
  List<Map<String, dynamic>> _savedPeople = [];
  // Kua Hisab records only the water we gave from our own well.
  static const String _direction = 'Dusre ne hamara kua chalaya';
  String _well = 'Solar';
  bool _saving = false;

  @override
  void dispose() {
    for (final c in [_oneMinutes, _solar, _diesel, _cash, _paid, _note, _manualPerson]) { c.dispose(); }
    super.dispose();
  }


  List<Map<String, dynamic>> _contactRows() =>
      _storage.records('contacts')
          .where((contact) => (contact['name'] ?? '').toString().trim().isNotEmpty)
          .toList()
        ..sort((a, b) => (a['name'] ?? '').toString().toLowerCase()
            .compareTo((b['name'] ?? '').toString().toLowerCase()));

  Future<void> _loadPeople() async {
    await SavedContactService.migrateLegacyKuaPeople(_storage);
    if (mounted) {
      setState(() => _savedPeople = _contactRows());
    }
  }

  Future<void> _addSavedPerson({String? name}) async {
    final controller = TextEditingController(text: name ?? '');
    final value = await showDialog<String>(context: context, builder: (ctx) => AlertDialog(
      title: const Text('Vyakti ka naam add karein'),
      content: TextField(controller: controller, autofocus: true, decoration: const InputDecoration(labelText: 'Naam')),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () { final n=controller.text.trim(); if(n.isNotEmpty) Navigator.pop(ctx,n); }, child: const Text('Add')),
      ],
    ));
    controller.dispose();
    if (value == null || value.trim().isEmpty) return;
    final saved = await SavedContactService.save(_storage, name: value.trim());
    final prefs = await SharedPreferences.getInstance();
    final legacy = prefs.getStringList('kua_saved_people') ?? [];
    if (!legacy.any((n) => n.toLowerCase() == saved['name'].toString().toLowerCase())) {
      legacy.add(saved['name'].toString());
      await prefs.setStringList('kua_saved_people', legacy);
    }
    if (mounted) setState(() {
      _savedPeople = _contactRows();
      _kuaContactId = saved['id'].toString();
      _person = saved['name'].toString();
      _manualPerson.clear();
    });
  }

  Future<void> _pickPerson() async {
    try {
      final saved = await SavedContactService.pickAndSave(_storage);
      if (saved == null || !mounted) return;
      final prefs = await SharedPreferences.getInstance();
      final legacy = prefs.getStringList('kua_saved_people') ?? [];
      if (!legacy.any((n) => n.toLowerCase() == saved['name'].toString().toLowerCase())) {
        legacy.add(saved['name'].toString());
        await prefs.setStringList('kua_saved_people', legacy);
      }
      setState(() {
        _savedPeople = _contactRows();
        _kuaContactId = saved['id'].toString();
        _person = saved['name'].toString();
        _manualPerson.clear();
      });
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Contact select nahi hua: $e')));
    }
  }

  Map<String, int> get _minutes {
    if (_well == 'Solar') return {'Solar': int.tryParse(_oneMinutes.text) ?? 0};
    if (_well == 'Diesel') return {'Diesel': int.tryParse(_oneMinutes.text) ?? 0};
    if (_well == 'Both same') {
      final m = int.tryParse(_oneMinutes.text) ?? 0;
      return {'Solar': m, 'Diesel': m};
    }
    return {'Solar': int.tryParse(_solar.text) ?? 0, 'Diesel': int.tryParse(_diesel.text) ?? 0};
  }

  Future<void> _save() async {
    if (_saving) return;
    final mins = _minutes;
    if (mins.values.any((m) => m <= 0)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Kua ke minutes sahi bharein')));
      return;
    }
    final cash = double.tryParse(_cash.text) ?? 0;
    final paid = double.tryParse(_paid.text) ?? 0;
    if (cash < 0 || paid < 0 || paid > cash) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Cash aur paid amount sahi bharein')));
      return;
    }
    setState(() => _saving = true);
    try {
      final now = DateTime.now();
      final exchangeOwedMinutes = mins.values.fold<int>(0, (sum, value) => sum + value);
      final contactName = _manualPerson.text.trim().isNotEmpty
          ? _manualPerson.text.trim()
          : (_person.trim().isEmpty ? 'Samne wala' : _person.trim());
      await _storage.addRecord('khet', {
        'id': now.microsecondsSinceEpoch.toString(),
        'type': 'KUA',
        'contact': contactName,
        'contactId': _manualPerson.text.trim().isEmpty ? _kuaContactId : null,
        'direction': _direction,
        'wellSelection': _well,
        'wellMinutes': mins,
        'exchangeMinutes': exchangeOwedMinutes,
        'waterOwedMinutes': exchangeOwedMinutes,
        'waterExchangedMinutes': 0,
        'waterRemainingMinutes': exchangeOwedMinutes,
        'waterExchangeHistory': <Map<String, dynamic>>[],
        'waterPaymentPending': exchangeOwedMinutes > 0,
        'cashAmount': cash,
        'cashPaid': paid,
        'cashBalance': cash - paid,
        'cashStatus': paid >= cash ? 'PAID' : (paid > 0 ? 'PARTIAL' : 'PENDING'),
        'payments': paid > 0
            ? <Map<String, dynamic>>[{'amount': paid, 'direction': 'Liya', 'date': now.toIso8601String(), 'balanceBefore': cash, 'balanceAfter': cash - paid}]
            : <Map<String, dynamic>>[],
        'note': _note.text.trim(),
        'date': now.toIso8601String(),
      });
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Save error: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void initState() { super.initState(); _loadPeople(); }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Kua Hisab')),
    body: ListView(padding: const EdgeInsets.all(16), children: [
      Row(children: [
        Expanded(child: DropdownButtonFormField<String>(
          initialValue: _savedPeople.any((contact) => contact['id'].toString() == _kuaContactId)
              ? _kuaContactId : null,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Saved person / Kua chalane wala'),
          hint: const Text('Vyakti select karein'),
          items: _savedPeople.map((contact) {
            final name = (contact['name'] ?? '').toString();
            final phone = (contact['phone'] ?? '').toString().trim();
            return DropdownMenuItem<String>(
              value: contact['id'].toString(),
              child: Text(phone.isEmpty ? name : '$name · $phone',
                overflow: TextOverflow.ellipsis),
            );
          }).toList(),
          onChanged: (id) {
            final matches = _savedPeople.where((contact) => contact['id'].toString() == id).toList();
            if (matches.isEmpty) return;
            setState(() {
              _kuaContactId = id;
              _person = (matches.first['name'] ?? '').toString();
              _manualPerson.clear();
            });
          },
        )),
        IconButton(tooltip: 'Contact se add', onPressed: _pickPerson, icon: const Icon(Icons.contacts_outlined)),
        IconButton(tooltip: 'Naam manually add', onPressed: () => _addSavedPerson(), icon: const Icon(Icons.person_add_alt_1)),
      ]),
      const SizedBox(height: 8),
      TextField(controller: _manualPerson, decoration: const InputDecoration(labelText: 'Ya naam manually likhein (optional)'), onChanged: (_) => setState(() { _person = ''; _kuaContactId = null; })),
      const SizedBox(height: 12),
      Card(
        color: const Color(0xFFE8F5EF),
        child: const ListTile(
          dense: true,
          leading: Icon(Icons.water_drop_outlined, color: Color(0xFF176B52)),
          title: Text('Humne apne kuye se pani diya'),
          subtitle: Text('Yeh entry sirf tab hogi jab doosre vyakti ne hamara kua chalaya ho.'),
        ),
      ),
      const SizedBox(height: 12),
      DropdownButtonFormField<String>(
        value: _well,
        decoration: const InputDecoration(labelText: 'Kaunsa kua?'),
        items: const [
          DropdownMenuItem(value: 'Solar', child: Text('☀️ Solar wala')),
          DropdownMenuItem(value: 'Diesel', child: Text('⛽ Diesel wala')),
          DropdownMenuItem(value: 'Both same', child: Text('🔄 Dono — barabar minutes')),
          DropdownMenuItem(value: 'Both different', child: Text('🔄 Dono — alag minutes')),
        ],
        onChanged: (v) => setState(() => _well = v ?? _well),
      ),
      const SizedBox(height: 12),
      if (_well == 'Both different') ...[
        TextField(controller: _solar, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Solar minutes')),
        const SizedBox(height: 8),
        TextField(controller: _diesel, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Diesel minutes')),
      ] else
        TextField(controller: _oneMinutes, keyboardType: TextInputType.number,
          decoration: InputDecoration(labelText: _well == 'Both same' ? 'Dono ke minutes (ek baar)' : 'Minutes')),
      const SizedBox(height: 12),
      TextField(controller: _cash, keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(labelText: 'Cash/rent ka total (₹)')),
      const SizedBox(height: 12),
      TextField(controller: _paid, keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: const InputDecoration(labelText: 'Cash payment (₹)')),
      const SizedBox(height: 12),
      TextField(controller: _note, decoration: const InputDecoration(labelText: 'Note (optional)')),
      const SizedBox(height: 20),
      FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving…' : 'Save Kua Hisab')),
    ]),
  );
}

class AddTractorWorkScreen extends StatefulWidget {
  const AddTractorWorkScreen({super.key});

  @override
  State<AddTractorWorkScreen> createState() => _AddTractorWorkScreenState();
}

class _AddTractorWorkScreenState extends State<AddTractorWorkScreen> {
  final _storage = StorageBackupService.instance;
  final _work = TextEditingController();
  final _total = TextEditingController();
  final _paid = TextEditingController(text: '0');
  final _note = TextEditingController();
  final _ownerNameController = TextEditingController();
  final _photos = <String>[];
  String? _customerName;
  String? _customerPhone;
  String? _plotId;
  String _plotScope = 'KHET';
  final List<String> _plotIds = [];
  DateTime? _dueDate;
  bool _saving = false;

  @override
  void dispose() {
    _work.dispose();
    _total.dispose();
    _paid.dispose();
    _note.dispose();
    _ownerNameController.dispose();
    super.dispose();
  }

  void _error(String message) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  String? _customerContactId;

  List<Map<String, dynamic>> get _savedContacts => _storage.records('contacts');

  void _selectCustomer(Map<String, dynamic>? contact) {
    if (contact == null) return;
    setState(() {
      _customerContactId = contact['id'].toString();
      _customerName = (contact['name'] ?? '').toString();
      _ownerNameController.text = _customerName ?? '';
      _customerPhone = (contact['phone'] ?? '').toString();
    });
  }

  Future<void> _pickCustomer() async {
    try {
      final contact = await SavedContactService.pickAndSave(_storage);
      if (contact != null && mounted) _selectCustomer(contact);
    } catch (error) {
      _error('Could not pick customer: $error');
    }
  }

  List<Map<String, dynamic>> get _ownedPlots => _storage.records('plots')
      .where((plot) => plot['isMine'] == true)
      .toList();

  List<String> _selectedPlotLabels() {
    final labels = <String>[];
    for (final plot in _ownedPlots.where((plot) => _plotIds.contains(plot['id'].toString()))) {
      final crop = currentCropForPlot(_storage, plot['id']);
      labels.add(crop.isEmpty ? plotLabel(plot) : '${plotLabel(plot)} ($crop)');
    }
    return labels;
  }

  Future<void> _pickMultiplePlots() async {
    final plots = _ownedPlots;
    if (plots.isEmpty) {
      _error('Pehle Khet Map mein apne kille add karein.');
      return;
    }
    final picked = await showModalBottomSheet<List<String>>(
      context: context, isScrollControlled: true,
      builder: (sheetContext) {
        final temporary = List<String>.from(_plotIds);
        return StatefulBuilder(
          builder: (context, setSheetState) => SafeArea(
            child: SizedBox(height: MediaQuery.of(context).size.height * 0.72,
              child: Column(children: [
                Padding(padding: const EdgeInsets.fromLTRB(16, 16, 8, 8),
                  child: Row(children: [
                    const Expanded(child: Text('Tractor work ke kille select karein',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
                    IconButton(onPressed: () => Navigator.pop(sheetContext), icon: const Icon(Icons.close)),
                  ])),
                Expanded(child: ListView(children: plots.map((plot) {
                  final id = plot['id'].toString();
                  final crop = currentCropForPlot(_storage, id);
                  final label = crop.isEmpty ? '${plotLabel(plot)} (Fasal nahi)' : '${plotLabel(plot)} ($crop)';
                  return CheckboxListTile(value: temporary.contains(id), title: Text(label),
                    controlAffinity: ListTileControlAffinity.leading,
                    onChanged: (checked) => setSheetState(() {
                      if (checked == true) { if (!temporary.contains(id)) temporary.add(id); }
                      else { temporary.remove(id); }
                    }));
                }).toList())),
                Padding(padding: const EdgeInsets.all(16), child: SizedBox(width: double.infinity,
                  child: FilledButton(onPressed: () => Navigator.pop(sheetContext, temporary),
                    child: Text('Done · ${temporary.length} kille selected')))),
              ]),
            ),
          ),
        );
      },
    );
    if (picked != null && mounted) setState(() => _plotIds..clear()..addAll(picked));
  }

  Widget _tractorPlotScopeFields() {
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      DropdownButtonFormField<String>(
        initialValue: _plotScope,
        decoration: const InputDecoration(labelText: 'Killa / Field', prefixIcon: Icon(Icons.grid_view_outlined)),
        items: const [
          DropdownMenuItem(value: 'KHET', child: Text('पूरा खेत')),
          DropdownMenuItem(value: 'SINGLE', child: Text('एक किला')),
          DropdownMenuItem(value: 'MULTIPLE', child: Text('कई किले (Multiple Selection)')),
        ],
        onChanged: (value) => setState(() {
          _plotScope = value ?? 'KHET';
          if (_plotScope != 'SINGLE') _plotId = null;
          if (_plotScope != 'MULTIPLE') _plotIds.clear();
        }),
      ),
      if (_plotScope == 'SINGLE') ...[
        const SizedBox(height: 10),
        _tractorPlotScopeFields(),
      ],
      if (_plotScope == 'MULTIPLE') ...[
        const SizedBox(height: 10),
        OutlinedButton.icon(onPressed: _pickMultiplePlots, icon: const Icon(Icons.checklist),
          label: Text(_plotIds.isEmpty ? 'Kille select karein' :
            '${_plotIds.length} kille selected · ${_selectedPlotLabels().join(', ')}')),
      ],
    ]);
  }

  Future<void> _pickPhotos() async {
    try {
      final images = await _picker.pickMultiImage(imageQuality: 88);
      for (final image in images) {
        _photos.add(await _storage.keepFile(image.path, folder: 'KhetPhotos'));
      }
      if (mounted) setState(() {});
    } catch (error) {
      _error('Could not add bill photos: $error');
    }
  }

  final ImagePicker _picker = ImagePicker();

  Future<void> _selectDueDate() async {
    final now = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: _dueDate ?? now,
      firstDate: DateTime(now.year - 1),
      lastDate: DateTime(now.year + 10),
    );
    if (picked != null && mounted) {
      setState(() => _dueDate = picked);
      await FutureDateReminderPrompt.check(
        context,
        date: picked,
        taskTitle: 'Tractor payment follow-up',
        details: 'Tractor payment due date',
      );
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final total = double.tryParse(_total.text.trim()) ?? 0;
    final paid = double.tryParse(_paid.text.trim()) ?? 0;
    _customerName = _ownerNameController.text.trim();
    if ((_customerName ?? '').isEmpty) {
      _error('Tractor malik ka naam likhein ya contact se select karein');
      return;
    }
    if (_plotScope == 'SINGLE' && _plotId == null) {
      _error('Ek killa select karein, ya poora khet choose karein');
      return;
    }
    if (_plotScope == 'MULTIPLE' && _plotIds.isEmpty) {
      _error('Kam se kam ek killa select karein');
      return;
    }
    if (_work.text.trim().isEmpty || total <= 0 || paid < 0 || paid > total) {
      _error('Enter work and valid total/paid amount');
      return;
    }
    setState(() => _saving = true);
    try {
      final now = DateTime.now();
      final balance = total - paid;
      await _storage.addRecord('khet', {
        'id': now.microsecondsSinceEpoch.toString(),
        'type': 'TRACTOR',
        'customerName': _customerName,
        'ownerName': _customerName,
        'customerContactId': _customerContactId,
        'customerPhone': (_customerPhone ?? '').trim().isEmpty ? null : _customerPhone,
        'plotScope': _plotScope,
        'plotId': _plotScope == 'SINGLE' ? _plotId : null,
        'plotIds': _plotScope == 'MULTIPLE' ? List<String>.from(_plotIds) : <String>[],
        'plotLabelsSnapshot': _plotScope == 'SINGLE' && _plotId != null
            ? <String>[plotLabelForId(_storage, _plotId)]
            : (_plotScope == 'MULTIPLE' ? _selectedPlotLabels() : <String>[]),
        'contact': _customerName,
        'work': _work.text.trim(),
        'title': _work.text.trim(),
        'totalAmount': total,
        'price': total.toString(),
        'paidAmount': paid,
        'balance': balance,
        'status': balance <= 0 ? 'PAID' : (paid > 0 ? 'PARTIAL' : 'PENDING'),
        'dueDate': _dueDate?.toIso8601String(),
        'itemPhoto': _photos.isEmpty ? null : _photos.first,
        'itemPhotos': _photos,
        'billPhoto': _photos.isEmpty ? null : _photos.first,
        'billPhotos': _photos,
        'note': _note.text.trim(),
        'payments': paid > 0 ? [{'amount': paid, 'direction': 'Diya', 'date': now.toIso8601String(), 'isInitial': true, 'balanceBefore': total, 'balanceAfter': balance}] : <Map<String, dynamic>>[],
        'date': now.toIso8601String(),
      });
      if (mounted) Navigator.pop(context);
    } catch (error) {
      _error('Could not save tractor work: $error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Add Tractor Work')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        DropdownButtonFormField<String>(
          initialValue: _savedContacts.any((contact) => contact['id'].toString() == _customerContactId)
              ? _customerContactId : null,
          isExpanded: true,
          decoration: const InputDecoration(
            labelText: 'Saved person / Tractor malik',
            prefixIcon: Icon(Icons.person_outline),
          ),
          hint: const Text('Dropdown se vyakti chunein'),
          items: _savedContacts.map((contact) => DropdownMenuItem(
            value: contact['id'].toString(),
            child: Text(
              (contact['name'] ?? '').toString() +
              ((contact['phone'] ?? '').toString().trim().isEmpty
                ? '' : ' · ${contact['phone']}'),
              overflow: TextOverflow.ellipsis,
            ),
          )).toList(),
          onChanged: (id) {
            final match = _savedContacts.where((contact) => contact['id'].toString() == id).toList();
            if (match.isNotEmpty) _selectCustomer(match.first);
          },
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: _pickCustomer,
          icon: const Icon(Icons.contacts_outlined),
          label: const Text('Phone Contacts se naya / saved person chunein'),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _ownerNameController,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(
            labelText: 'Ya naam manually likhein',
            prefixIcon: Icon(Icons.edit_outlined),
          ),
          onChanged: (value) => setState(() {
            _customerName = value.trim();
            _customerContactId = null;
            _customerPhone = null;
          }),
        ),
        if ((_customerPhone ?? '').isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Phone: $_customerPhone', style: const TextStyle(color: Colors.black54)),
          ),
        const SizedBox(height: 12),
        _tractorPlotScopeFields(),
        const SizedBox(height: 12),
        TextField(controller: _work, textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Work done (ploughing, rotavator, sowing...)')),
        const SizedBox(height: 12),
        TextField(controller: _total, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Total bill amount (₹)')),
        const SizedBox(height: 12),
        TextField(controller: _paid, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Already paid (₹)')),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _selectDueDate,
          icon: const Icon(Icons.event),
          label: Text(_dueDate == null ? 'Set payment due date (optional)' : 'Due: ${DateFormat('dd MMM yyyy').format(_dueDate!)}'),
        ),
        const SizedBox(height: 12),
        VoiceDictationField(
          controller: _note,
          label: 'Note (optional)',
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(onPressed: _pickPhotos, icon: const Icon(Icons.photo_library_outlined),
          label: const Text('Add bill / work photos')),
        if (_photos.isNotEmpty)
          Wrap(spacing: 6, children: _photos.map((path) => mediaThumbnail(path, size: 68)).toList()),
        const SizedBox(height: 22),
        FilledButton(onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save Tractor Work')),
      ],
    ),
  );
}
class KhetPurchaseScreen extends StatefulWidget {
  const KhetPurchaseScreen({super.key});
  @override
  State<KhetPurchaseScreen> createState() => _KhetPurchaseScreenState();
}

class _KhetPurchaseScreenState extends State<KhetPurchaseScreen> {
  final _storage = StorageBackupService.instance;
  final _picker = ImagePicker();
  final _item = TextEditingController();
  final _qty = TextEditingController();
  final _total = TextEditingController();
  final _paid = TextEditingController(text: '0');
  final _note = TextEditingController();
  String? _vendorId;
  String _category = 'Dawai';
  String _unit = 'Packet';
  DateTime _billDate = DateTime.now();
  DateTime? _due;
  String? _billPhoto, _itemPhoto;
  bool _saving = false;

  List<Map<String, dynamic>> get contacts => _storage.records('contacts');
  @override
  void dispose() {
    for (final c in [_item, _qty, _total, _paid, _note]) { c.dispose(); }
    super.dispose();
  }
  void _error(String s) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(s)));
  }
  Future<void> _pickVendor() async {
    try {
      final contact = await SavedContactService.pickAndSave(_storage, contactType: 'FARM_VENDOR');
      if (contact != null && mounted) setState(() => _vendorId = contact['id'].toString());
    } catch (e) { _error('Contact select nahi hua: $e'); }
  }
  Future<void> _manualVendor() async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final result = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Dukaan wale ka naam'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          TextField(controller: name, decoration: const InputDecoration(labelText: 'Naam')),
          TextField(controller: phone, keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Phone optional')),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, {
            'name': name.text.trim(), 'phone': phone.text.trim()
          }), child: const Text('Save')),
        ],
      ),
    );
    name.dispose(); phone.dispose();
    if (result == null || (result['name'] ?? '').isEmpty) return;
    final saved = await SavedContactService.save(
      _storage,
      name: result['name']!,
      phone: result['phone']!,
      contactType: 'FARM_VENDOR',
    );
    if (mounted) setState(() => _vendorId = saved['id'].toString());
  }
  Future<void> _date(bool due) async {
    final now = DateTime.now();
    final picked = await showDatePicker(context: context,
      initialDate: due ? (_due ?? now) : _billDate,
      firstDate: DateTime(now.year - 8), lastDate: DateTime(now.year + 8));
    if (picked != null && mounted) {
      setState(() { if (due) { _due = picked; } else { _billDate = picked; } });
    }
  }
  Future<void> _photo(bool bill, ImageSource source) async {
    try {
      final picked = await _picker.pickImage(source: source, imageQuality: 88);
      if (picked == null) return;
      final saved = await _storage.keepFile(picked.path, folder: 'KhetPhotos');
      if (mounted) setState(() { if (bill) { _billPhoto = saved; } else { _itemPhoto = saved; } });
    } catch (e) { _error('Photo save nahi hui: $e'); }
  }
  Future<void> _save() async {
    if (_saving) return;
    final title = _item.text.trim();
    final qty = double.tryParse(_qty.text.trim()) ?? 0;
    final total = double.tryParse(_total.text.trim()) ?? 0;
    final paid = double.tryParse(_paid.text.trim()) ?? 0;
    final vendor = contacts.where((c) => c['id'] == _vendorId).toList();
    if (title.isEmpty || _vendorId == null || vendor.isEmpty) {
      _error('Samaan aur dukaan wale ka naam zaroor bharein'); return;
    }
    if (total <= 0 || paid < 0 || paid > total || qty < 0) {
      _error('Bill, quantity aur paid amount sahi bharein'); return;
    }
    setState(() => _saving = true);
    try {
      final now = DateTime.now();
      final id = now.microsecondsSinceEpoch.toString();
      final v = vendor.first;
      await _storage.addRecord('khet', {
        'id': id, 'type': 'KHET_PURCHASE', 'purchaseCategory': _category,
        'title': title, 'quantity': qty, 'unit': _unit,
        'vendorId': _vendorId, 'vendorName': v['name'], 'vendorPhone': v['phone'],
        'totalAmount': total, 'price': total, 'paidAmount': paid,
        'balance': total - paid, 'status': paid >= total ? 'PAID' : (paid > 0 ? 'PARTIAL' : 'PENDING'),
        'invoiceDate': DateTime(_billDate.year, _billDate.month, _billDate.day).toIso8601String(),
        'date': DateTime(_billDate.year, _billDate.month, _billDate.day).toIso8601String(),
        'dueDate': _due?.toIso8601String(), 'billPhoto': _billPhoto,
        'billPhotos': _billPhoto == null ? [] : [_billPhoto],
        'itemPhoto': _itemPhoto, 'itemPhotos': _itemPhoto == null ? [] : [_itemPhoto],
        'note': _note.text.trim(),
        'payments': paid > 0 ? [{'amount': paid, 'direction': 'Diya', 'date': now.toIso8601String(), 'isInitial': true, 'balanceBefore': total, 'balanceAfter': total - paid}] : [],
        'createdAt': now.toIso8601String()
      });
      if (mounted) Navigator.pop(context);
    } catch (e) { _error('Purchase save nahi hui: $e'); }
    finally { if (mounted) setState(() => _saving = false); }
  }
  Widget _photoRow(String label, bool bill, String? path) => Column(
    crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
      Wrap(spacing: 8, children: [
        TextButton.icon(onPressed: () => _photo(bill, ImageSource.camera),
          icon: const Icon(Icons.camera_alt), label: const Text('Camera')),
        TextButton.icon(onPressed: () => _photo(bill, ImageSource.gallery),
          icon: const Icon(Icons.photo), label: const Text('Gallery')),
      ]),
      if (path != null) Row(children: [
        mediaThumbnail(path, size: 80),
        IconButton(onPressed: () => setState(() {
          if (bill) { _billPhoto = null; } else { _itemPhoto = null; }
        }), icon: const Icon(Icons.delete_outline, color: Colors.red))
      ]),
    ]);
  @override
  Widget build(BuildContext context) {
    final selected = contacts.where((c) => c['id'] == _vendorId).toList();
    final total = double.tryParse(_total.text) ?? 0;
    final paid = double.tryParse(_paid.text) ?? 0;
    return Scaffold(
      appBar: AppBar(title: const Text('Dawai / Khaad Purchase')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        DropdownButtonFormField<String>(initialValue: _category,
          decoration: const InputDecoration(labelText: 'Category'),
          items: ['Dawai', 'Fertilizer', 'Beej', 'Other'].map((v) =>
            DropdownMenuItem(value: v, child: Text(v))).toList(),
          onChanged: (v) => setState(() => _category = v ?? _category)),
        const SizedBox(height: 8),
        TextField(controller: _item, decoration: const InputDecoration(labelText: 'Samaan ka naam (DAP, Urea, dawa etc.)')),
        Row(children: [
          Expanded(child: TextField(controller: _qty, keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: const InputDecoration(labelText: 'Quantity'))),
          const SizedBox(width: 8),
          Expanded(child: DropdownButtonFormField<String>(initialValue: _unit,
            decoration: const InputDecoration(labelText: 'Unit'),
            items: ['Packet', 'Bottle', 'Bag', 'Kg', 'Litre', 'Piece', 'Other'].map((v) =>
              DropdownMenuItem(value: v, child: Text(v))).toList(),
            onChanged: (v) => setState(() => _unit = v ?? _unit))),
        ]),
        OutlinedButton.icon(onPressed: () => _date(false), icon: const Icon(Icons.calendar_month),
          label: Text('Bill date: ${dateLabel(_billDate)}')),
        OutlinedButton.icon(onPressed: _pickVendor, icon: const Icon(Icons.contacts),
          label: Text(selected.isEmpty ? 'Phone contact se shop/person' : 'Selected: ${selected.first['name']}')),
        Builder(builder: (context) {
          // Use the shared KHATA contact book so people saved in Pani,
          // Tractor and Person-to-person ledgers are reusable here too.
          final savedVendors = contacts.toList()
            ..sort((a, b) => (a['name'] ?? '').toString().toLowerCase()
              .compareTo((b['name'] ?? '').toString().toLowerCase()));
          final validVendorId = savedVendors.any((c) => c['id'].toString() == _vendorId)
              ? _vendorId : null;
          return DropdownButtonFormField<String>(
            initialValue: validVendorId,
            decoration: InputDecoration(
              labelText: 'Saved person / dukaan wale',
              hintText: savedVendors.isEmpty ? 'Pehle shop save/pick karein' : 'Dukaan chunein',
            ),
            items: savedVendors.map((c) {
              final name = (c['name'] ?? '').toString();
              final phone = (c['phone'] ?? '').toString().trim();
              return DropdownMenuItem<String>(
                value: c['id'].toString(),
                child: Text(
                  phone.isEmpty ? name : '$name · $phone',
                  overflow: TextOverflow.ellipsis,
                ),
              );
            }).toList(),
            onChanged: (v) => setState(() => _vendorId = v),
          );
        }),
        TextButton.icon(onPressed: _manualVendor, icon: const Icon(Icons.person_add),
          label: const Text('Naya dukaan wala save karein')),
        TextField(controller: _total, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Total bill ₹')),
        TextField(controller: _paid, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          onChanged: (_) => setState(() {}), decoration: const InputDecoration(labelText: 'Abhi diya ₹')),
        Card(child: ListTile(title: Text('Pending: ₹${(total - paid).clamp(0, double.infinity).toStringAsFixed(0)}'),
          subtitle: Text(paid >= total ? 'Paid' : 'Udhar / pending'))),
        if (total > paid) OutlinedButton.icon(onPressed: () => _date(true),
          icon: const Icon(Icons.event), label: Text(_due == null ? 'Due date (optional)' : 'Due: ${dateLabel(_due!)}')),
        VoiceDictationField(controller: _note, label: 'Note optional'),
        const SizedBox(height: 10), _photoRow('Bill ki photo', true, _billPhoto),
        const SizedBox(height: 10), _photoRow('Dawai / samaan ki photo', false, _itemPhoto),
        const SizedBox(height: 16), FilledButton(onPressed: _saving ? null : _save,
          child: Text(_saving ? 'Saving…' : 'Save Purchase')),
      ]),
    );
  }
}

class KhetVendorLedgerScreen extends StatefulWidget {
  const KhetVendorLedgerScreen({required this.vendorId, required this.vendorName, super.key});
  final String vendorId, vendorName;
  @override
  State<KhetVendorLedgerScreen> createState() => _KhetVendorLedgerScreenState();
}
class _KhetVendorLedgerScreenState extends State<KhetVendorLedgerScreen> {
  final _storage = StorageBackupService.instance;
  double _n(dynamic v) => v is num ? v.toDouble() : double.tryParse((v ?? '').toString()) ?? 0;
  List<Map<String, dynamic>> get purchases => _storage.records('khet')
    .where((r) => r['type'] == 'KHET_PURCHASE' && r['vendorId'] == widget.vendorId).toList();
  List<Map<String, dynamic>> get payments => _storage.records('khet')
    .where((r) => r['type'] == 'KHET_PURCHASE_PAYMENT' && r['vendorId'] == widget.vendorId).toList();
  double get balance => purchases.fold<double>(0, (s, r) => s + _n(r['totalAmount']) - _n(r['paidAmount']))
    - payments.fold<double>(0, (s, r) => s + _n(r['amount']));
  Future<void> _addPayment() async {
    final amount = TextEditingController(), note = TextEditingController();
    DateTime date = DateTime.now();
    String direction = 'Diya';
    final before = balance;
    final refundablePaid = purchases.fold<double>(0, (sum, row) => sum + _n(row['paidAmount'])) +
        payments.fold<double>(0, (sum, row) => sum + _n(row['amount']));
    final result = await showDialog<Map<String, dynamic>>(context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setD) => AlertDialog(
        title: Text('Payment · ${widget.vendorName}'),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          Text('Current balance ₹${before.toStringAsFixed(0)}'),
          DropdownButtonFormField<String>(
            value: direction,
            decoration: const InputDecoration(labelText: 'Payment type'),
            items: const [
              DropdownMenuItem(value: 'Diya', child: Text('Paise diye')),
              DropdownMenuItem(value: 'Liya', child: Text('Paise wapas liye')),
            ],
            onChanged: (value) => setD(() => direction = value ?? direction),
          ),
          TextField(controller: amount, keyboardType: const TextInputType.numberWithOptions(decimal: true),
            onChanged: (_) => setD(() {}),
            decoration: InputDecoration(labelText: direction == 'Diya' ? 'Payment amount ₹' : 'Refund received ₹')),
          TextField(controller: note, decoration: const InputDecoration(labelText: 'Note')),
          OutlinedButton(onPressed: () async {
            final d = await showDatePicker(context: ctx, initialDate: date,
              firstDate: DateTime(2000), lastDate: DateTime.now().add(const Duration(days: 3650)));
            if (d != null) setD(() => date = d);
          }, child: Text('Date: ${dateLabel(date)}')),
          Text('Iske baad balance ₹${(before + (direction == 'Diya' ? -_n(amount.text) : _n(amount.text))).toStringAsFixed(0)}'),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () {
            final n = double.tryParse(amount.text.trim()) ?? 0;
            final limit = direction == 'Diya' ? before.clamp(0, double.infinity).toDouble() : refundablePaid.clamp(0, double.infinity).toDouble();
            if (n <= 0 || n > limit + 0.009) {
              ScaffoldMessenger.of(ctx).showSnackBar(
                SnackBar(content: Text('1 se ₹${limit.toStringAsFixed(0)} ke beech amount bharein')));
              return;
            }
            Navigator.pop(ctx, {'amount': n, 'direction': direction, 'note': note.text, 'date': date});
          }, child: const Text('Save')),
        ],
      )));
    amount.dispose(); note.dispose();
    if (result == null) return;
    final rawAmount = (result['amount'] as num).toDouble();
    final directionSaved = result['direction'] as String;
    final signedAmount = directionSaved == 'Diya' ? rawAmount : -rawAmount;
    await _storage.addRecord('khet', {
      'id': DateTime.now().microsecondsSinceEpoch.toString(), 'type': 'KHET_PURCHASE_PAYMENT',
      'vendorId': widget.vendorId, 'vendorName': widget.vendorName, 'amount': signedAmount,
      'direction': directionSaved,
      'date': (result['date'] as DateTime).toIso8601String(), 'note': result['note'],
      'allocationMethod': 'OLDEST_BILL_FIRST',
      'balanceBefore': before,
      'balanceAfter': before - signedAmount,
    });
    if (mounted) setState(() {});
  }
  Widget _line(String label, double value, {bool bold = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
      Text(label, style: TextStyle(fontWeight: bold ? FontWeight.w800 : null)),
      Text('₹${value.toStringAsFixed(0)}', style: TextStyle(
        fontWeight: bold ? FontWeight.w800 : null,
        color: bold ? (balance > 0 ? Colors.red : Colors.green) : null)),
    ]));
  @override
  Widget build(BuildContext context) {
    final rows = [...purchases, ...payments]..sort((a, b) =>
      (a['date'] ?? '').toString().compareTo((b['date'] ?? '').toString()));
    final bought = purchases.fold<double>(0, (s, r) => s + _n(r['totalAmount']));
    final atPurchase = purchases.fold<double>(0, (s, r) => s + _n(r['paidAmount']));
    final later = payments.fold<double>(0, (s, r) => s + _n(r['amount']));
    return Scaffold(
      appBar: AppBar(title: Text('${widget.vendorName} · Khata')),
      body: Column(children: [
        Card(margin: const EdgeInsets.all(12), child: Padding(padding: const EdgeInsets.all(12),
          child: Column(children: [
            _line('Total purchase', bought), _line('Paid at purchase', atPurchase),
            _line('Later payments', later), const Divider(),
            _line(balance >= 0 ? 'Pending' : 'Advance', balance.abs(), bold: true),
            const Text('Payments adjust the oldest bill first.', style: TextStyle(fontSize: 12)),
          ]))),
        Expanded(child: rows.isEmpty ? const Center(child: Text('No purchase records')) :
          ListView.builder(itemCount: rows.length, itemBuilder: (ctx, i) {
            final r = rows[i];
            final isPurchase = r['type'] == 'KHET_PURCHASE';
            final date = DateTime.tryParse((r['date'] ?? '').toString()) ?? DateTime.now();
            final paymentBalance = r['balanceAfter'] == null
                ? ''
                : ' · Pehle baki ₹${_n(r['balanceBefore']).toStringAsFixed(0)} · Baad mein baki ₹${_n(r['balanceAfter']).toStringAsFixed(0)}';
            final subtitle = '${dateLabel(date)}'
              '${isPurchase ? ' · Bill ₹${_n(r['totalAmount']).toStringAsFixed(0)} · Paid ₹${_n(r['paidAmount']).toStringAsFixed(0)} · Pending ₹${(_n(r['totalAmount']) - _n(r['paidAmount'])).clamp(0, double.infinity).toStringAsFixed(0)}' : paymentBalance}'
              '${(r['note'] ?? '').toString().isEmpty ? '' : '\n${r['note']}'}';
            return ListTile(
              leading: Icon(isPurchase ? Icons.shopping_bag : Icons.payments),
              title: Text(isPurchase ? (r['title'] ?? 'Purchase').toString() : '${r['direction'] == 'Liya' ? 'Refund received' : 'Payment given'} ₹${_n(r['amount']).abs().toStringAsFixed(0)}'),
              subtitle: Text(subtitle),
            );
          })),
      ]),
      floatingActionButton: FloatingActionButton.extended(onPressed: _addPayment,
        icon: const Icon(Icons.payments), label: const Text('Add Payment')),
    );
  }
}
