import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import '../../../core/config/app_config.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/utils/snackbar_helper.dart';
import '../services/backup_api_service.dart';

/// Sauvegardes de la base de données : une copie automatique chaque jour dans Documents\LOGESCO\Sauvegardes, et une
/// sauvegarde manuelle à la demande. Réservé à l'administrateur, sur le poste qui héberge le serveur.
class BackupPage extends StatefulWidget {
  const BackupPage({super.key});

  /// L'écran n'a de sens que sur le poste qui héberge le serveur, pour un administrateur
  static bool get disponible {
    if (kIsWeb || AppConfig.isClientMode) return false;
    try {
      return Get.find<PermissionService>().isAdmin;
    } catch (_) {
      return false;
    }
  }

  @override
  State<BackupPage> createState() => _BackupPageState();
}

class _BackupPageState extends State<BackupPage> {
  final BackupApiService _service = BackupApiService();

  BackupState? _etat;
  String? _erreurLecture;
  bool _chargement = true;
  bool _enCours = false;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    setState(() {
      _chargement = true;
      _erreurLecture = null;
    });
    try {
      final etat = await _service.lire();
      if (mounted) setState(() => _etat = etat);
    } catch (e) {
      if (mounted) setState(() => _erreurLecture = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _chargement = false);
    }
  }

  Future<void> _sauvegarder() async {
    setState(() => _enCours = true);
    try {
      final nom = await _service.sauvegarder();
      SnackbarHelper.success('backup_created'.trParams({'name': nom}));
      await _charger();
    } catch (e) {
      SnackbarHelper.error(e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _enCours = false);
    }
  }

  Future<void> _ouvrirDossier(String dossier) async {
    try {
      // Le dossier est créé à la première sauvegarde : on le crée au besoin pour que l'Explorateur s'ouvre dessus
      final d = Directory(dossier);
      if (!d.existsSync()) d.createSync(recursive: true);
      if (Platform.isWindows) {
        await Process.run('explorer.exe', [dossier]);
      } else {
        await Clipboard.setData(ClipboardData(text: dossier));
        SnackbarHelper.info('backup_path_copied'.tr);
      }
    } catch (_) {
      await Clipboard.setData(ClipboardData(text: dossier));
      SnackbarHelper.info('backup_path_copied'.tr);
    }
  }

  String _date(DateTime d) => DateFormat('dd/MM/yyyy HH:mm').format(d);

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text('backup_title'.tr),
        actions: [IconButton(onPressed: _chargement ? null : _charger, icon: const Icon(Icons.refresh), tooltip: 'plain_refresh'.tr)],
      ),
      body: _corps(),
    );
  }

  Widget _corps() {
    if (_chargement && _etat == null) return const Center(child: CircularProgressIndicator());
    if (_erreurLecture != null && _etat == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.error_outline, size: 48, color: Colors.red.shade400),
            const SizedBox(height: 12),
            Text(_erreurLecture!, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(onPressed: _charger, child: Text('plain_refresh'.tr)),
          ]),
        ),
      );
    }
    final etat = _etat!;
    return RefreshIndicator(
      onRefresh: _charger,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (!etat.disponible) _carteIndisponible() else ...[
            _carteEtat(etat),
            const SizedBox(height: 12),
            _carteDossier(etat),
            const SizedBox(height: 12),
            _listeSauvegardes(etat),
          ],
        ],
      ),
    );
  }

  Widget _carteIndisponible() => Card(
        color: Colors.orange.shade50,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(children: [
            Icon(Icons.info_outline, color: Colors.orange.shade800),
            const SizedBox(width: 12),
            Expanded(child: Text('backup_unavailable'.tr)),
          ]),
        ),
      );

  Widget _carteEtat(BackupState etat) {
    final derniere = etat.derniere;
    final ok = etat.sauvegardeDuJour;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(ok ? Icons.verified_outlined : Icons.schedule, color: ok ? Colors.green : Colors.orange, size: 28),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(ok ? 'backup_auto_today_done'.tr : 'backup_auto_today_pending'.tr, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const SizedBox(height: 2),
                Text(
                  derniere == null
                      ? 'backup_none_yet'.tr
                      : 'backup_last'.trParams({'date': _date(derniere.date), 'type': derniere.automatique ? 'backup_type_auto'.tr : 'backup_type_manual'.tr}),
                  style: TextStyle(color: Colors.grey.shade700),
                ),
              ]),
            ),
          ]),
          if (etat.derniereErreur != null) ...[
            const SizedBox(height: 8),
            Text('${'backup_last_error'.tr}: ${etat.derniereErreur}', style: TextStyle(color: Colors.red.shade700, fontSize: 12)),
          ],
          const SizedBox(height: 16),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _enCours ? null : _sauvegarder,
              icon: _enCours ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.backup_outlined),
              label: Text(_enCours ? 'backup_in_progress'.tr : 'backup_now'.tr),
            ),
          ),
          const SizedBox(height: 10),
          Text('backup_info'.trParams({'auto': '${etat.conserveesAuto}', 'manual': '${etat.conserveesManuelles}'}), style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
        ]),
      ),
    );
  }

  Widget _carteDossier(BackupState etat) => Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('backup_folder'.tr, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            SelectableText(etat.dossier, style: TextStyle(color: Colors.grey.shade800)),
            const SizedBox(height: 8),
            Wrap(spacing: 8, children: [
              OutlinedButton.icon(onPressed: () => _ouvrirDossier(etat.dossier), icon: const Icon(Icons.folder_open), label: Text('backup_open_folder'.tr)),
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: etat.dossier));
                  SnackbarHelper.info('backup_path_copied'.tr);
                },
                icon: const Icon(Icons.copy),
                label: Text('backup_copy_path'.tr),
              ),
            ]),
            const SizedBox(height: 8),
            Text('backup_restore_hint'.tr, style: TextStyle(color: Colors.grey.shade600, fontSize: 12)),
          ]),
        ),
      );

  Widget _listeSauvegardes(BackupState etat) => Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text('backup_list_title'.trParams({'n': '${etat.sauvegardes.length}'}), style: const TextStyle(fontWeight: FontWeight.w700)),
            ),
            if (etat.sauvegardes.isEmpty)
              Padding(padding: const EdgeInsets.all(16), child: Text('backup_none_yet'.tr, style: TextStyle(color: Colors.grey.shade600)))
            else
              ...etat.sauvegardes.map((s) => ListTile(
                    dense: true,
                    leading: Icon(s.automatique ? Icons.schedule : Icons.touch_app_outlined, color: s.automatique ? Colors.blueGrey : Colors.teal),
                    title: Text(_date(s.date)),
                    subtitle: Text(s.nom, style: const TextStyle(fontSize: 11)),
                    trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Text(s.tailleLisible, style: const TextStyle(fontWeight: FontWeight.w600)),
                      Text(s.automatique ? 'backup_type_auto'.tr : 'backup_type_manual'.tr, style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
                    ]),
                  )),
          ]),
        ),
      );
}
