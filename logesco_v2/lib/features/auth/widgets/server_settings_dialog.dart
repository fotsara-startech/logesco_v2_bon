import 'package:flutter/material.dart';
import 'package:get/get.dart';
import '../../../core/config/app_config.dart';
import '../../../core/config/server_address.dart';
import '../../../core/utils/snackbar_helper.dart';

/// Choix de l'adresse du serveur LOGESCO, depuis l'écran de connexion (versions web, mobile et poste client).
/// L'adresse est testée puis mémorisée : elle sert à tous les lancements suivants, sans recompiler l'application.
class ServerSettingsDialog extends StatefulWidget {
  const ServerSettingsDialog({super.key});

  /// Ouvre la fenêtre ; renvoie true si l'adresse du serveur a changé
  static Future<bool> show(BuildContext context) async {
    final resultat = await showDialog<bool>(context: context, builder: (_) => const ServerSettingsDialog());
    return resultat ?? false;
  }

  @override
  State<ServerSettingsDialog> createState() => _ServerSettingsDialogState();
}

class _ServerSettingsDialogState extends State<ServerSettingsDialog> {
  late final TextEditingController _champ;
  bool _enTest = false;
  bool _enregistrement = false;

  /// Dernier test fait, avec l'adresse testée (un test ne vaut que pour l'adresse saisie à ce moment-là)
  ServerTestResult? _resultat;
  String? _adresseTestee;

  @override
  void initState() {
    super.initState();
    // Valeur de départ : l'adresse actuelle, sans le suffixe d'API
    _champ = TextEditingController(text: ServerAddress.origine(AppConfig.currentBaseUrl));
  }

  @override
  void dispose() {
    _champ.dispose();
    super.dispose();
  }

  String? get _adresse => ServerAddress.normalize(_champ.text);

  String _messageErreur(ServerTestResult r) {
    switch (r.erreur) {
      case ServerTestError.delai:
        return 'server_error_timeout'.tr;
      case ServerTestError.certificat:
        return 'server_error_certificate'.tr;
      case ServerTestError.reponseInattendue:
        return 'server_error_unexpected'.trParams({'detail': r.detail ?? ''});
      case ServerTestError.pasLogesco:
        return 'server_error_not_logesco'.tr;
      case ServerTestError.injoignable:
      case null:
        return 'server_error_unreachable'.tr;
    }
  }

  Future<ServerTestResult> _tester(String adresse) async {
    setState(() {
      _enTest = true;
      _resultat = null;
    });
    final r = await ServerAddress.test(adresse);
    if (mounted) {
      setState(() {
        _enTest = false;
        _resultat = r;
        _adresseTestee = adresse;
      });
    }
    return r;
  }

  Future<void> _enregistrer() async {
    final adresse = _adresse;
    if (adresse == null) return;
    setState(() => _enregistrement = true);
    try {
      // Un serveur qui ne répond pas n'est enregistré que si l'utilisateur le confirme (adresse pas encore en ligne, par exemple)
      var r = (_adresseTestee == adresse) ? _resultat : null;
      r ??= await _tester(adresse);
      if (!r!.ok) {
        final confirme = await showDialog<bool>(
              context: context,
              builder: (ctx) => AlertDialog(
                title: Text('server_save_anyway_title'.tr),
                content: Text('${_messageErreur(r!)}\n\n${'server_save_anyway_message'.tr}'),
                actions: [
                  TextButton(onPressed: () => Navigator.pop(ctx, false), child: Text('cancel'.tr)),
                  ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text('server_save_anyway_confirm'.tr)),
                ],
              ),
            ) ??
            false;
        if (!confirme) return;
      }
      final avant = AppConfig.currentBaseUrl;
      await AppConfig.saveServer(adresse);
      if (!mounted) return;
      Navigator.of(context).pop(avant != adresse);
      SnackbarHelper.success('server_saved'.trParams({'host': ServerAddress.libelle(adresse)}));
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  Future<void> _reinitialiser() async {
    final avant = AppConfig.currentBaseUrl;
    await AppConfig.resetServer();
    if (!mounted) return;
    Navigator.of(context).pop(avant != AppConfig.currentBaseUrl);
    SnackbarHelper.info('server_reset_done'.trParams({'host': ServerAddress.libelle(AppConfig.currentBaseUrl)}));
  }

  @override
  Widget build(BuildContext context) {
    final adresse = _adresse;
    final saisieVide = _champ.text.trim().isEmpty;
    final r = _resultat;
    return AlertDialog(
      title: Row(children: [const Icon(Icons.dns_outlined), const SizedBox(width: 10), Expanded(child: Text('server_settings_title'.tr))]),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('server_settings_info'.tr, style: TextStyle(color: Colors.grey.shade700, fontSize: 13)),
            const SizedBox(height: 12),
            Text(
              '${'server_current'.tr}: ${ServerAddress.libelle(AppConfig.currentBaseUrl)}${AppConfig.hasCustomServer ? '' : ' (${'server_default'.tr})'}',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _champ,
              autofocus: true,
              keyboardType: TextInputType.url,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: 'server_address_label'.tr,
                hintText: 'https://mon-serveur.onrender.com',
                border: const OutlineInputBorder(),
                prefixIcon: const Icon(Icons.link),
                errorText: (!saisieVide && adresse == null) ? 'server_address_invalid'.tr : null,
                helperText: adresse != null ? '${'server_address_used'.tr}: $adresse' : null,
                helperMaxLines: 2,
              ),
              onChanged: (_) => setState(() {
                _resultat = null;
                _adresseTestee = null;
              }),
              onSubmitted: (_) {
                if (adresse != null && !_enTest && !_enregistrement) _tester(adresse);
              },
            ),
            const SizedBox(height: 12),
            Row(children: [
              OutlinedButton.icon(
                onPressed: (adresse == null || _enTest || _enregistrement) ? null : () => _tester(adresse),
                icon: _enTest ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.network_check),
                label: Text(_enTest ? 'server_testing'.tr : 'server_test'.tr),
              ),
            ]),
            if (_enTest) Padding(padding: const EdgeInsets.only(top: 8), child: Text('server_testing_hint'.tr, style: TextStyle(fontSize: 12, color: Colors.grey.shade600))),
            if (r != null) ...[
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: r.ok ? Colors.green.shade50 : Colors.red.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: r.ok ? Colors.green.shade300 : Colors.red.shade300),
                ),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(r.ok ? Icons.check_circle : Icons.error_outline, color: r.ok ? Colors.green.shade700 : Colors.red.shade700, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      r.ok ? 'server_test_ok'.trParams({'db': r.baseDeDonnees ?? '?'}) : _messageErreur(r),
                      style: TextStyle(color: r.ok ? Colors.green.shade900 : Colors.red.shade900, fontSize: 13),
                    ),
                  ),
                ]),
              ),
            ],
          ]),
        ),
      ),
      actions: [
        if (AppConfig.hasCustomServer) TextButton(onPressed: (_enTest || _enregistrement) ? null : _reinitialiser, child: Text('server_reset'.tr)),
        TextButton(onPressed: _enregistrement ? null : () => Navigator.of(context).pop(false), child: Text('cancel'.tr)),
        ElevatedButton(
          onPressed: (adresse == null || _enTest || _enregistrement) ? null : _enregistrer,
          child: _enregistrement ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : Text('save'.tr),
        ),
      ],
    );
  }
}
