import 'package:json_annotation/json_annotation.dart';
import '../../customers/models/customer.dart';

part 'sale.g.dart';

@JsonSerializable()
class SellerSummary {
  final int id;
  final String nomUtilisateur;

  const SellerSummary({
    required this.id,
    required this.nomUtilisateur,
  });

  factory SellerSummary.fromJson(Map<String, dynamic> json) => _$SellerSummaryFromJson(json);
  Map<String, dynamic> toJson() => _$SellerSummaryToJson(this);
}

/// Zone (quartier) rattachée à un [CommercialSummary] — résumé minimal,
/// juste ce qu'il faut pour l'affichage sur une vente.
@JsonSerializable()
class CommercialZoneSummary {
  final int id;
  final String nom;
  @JsonKey(name: 'ville')
  final CommercialVilleSummary? ville;

  const CommercialZoneSummary({required this.id, required this.nom, this.ville});

  factory CommercialZoneSummary.fromJson(Map<String, dynamic> json) => _$CommercialZoneSummaryFromJson(json);
  Map<String, dynamic> toJson() => _$CommercialZoneSummaryToJson(this);
}

@JsonSerializable()
class CommercialVilleSummary {
  final int id;
  final String nom;

  const CommercialVilleSummary({required this.id, required this.nom});

  factory CommercialVilleSummary.fromJson(Map<String, dynamic> json) => _$CommercialVilleSummaryFromJson(json);
  Map<String, dynamic> toJson() => _$CommercialVilleSummaryToJson(this);
}

/// Commercial terrain attribué à une vente — fiche de référence, pas un
/// compte utilisateur (voir feature commercials). Distinct de [SellerSummary]
/// qui désigne la caissière ayant réellement encaissé la vente.
@JsonSerializable()
class CommercialSummary {
  final int id;
  final String nom;
  final String? prenom;
  final CommercialZoneSummary? zone;

  const CommercialSummary({required this.id, required this.nom, this.prenom, this.zone});

  factory CommercialSummary.fromJson(Map<String, dynamic> json) => _$CommercialSummaryFromJson(json);
  Map<String, dynamic> toJson() => _$CommercialSummaryToJson(this);

  String get nomComplet => prenom != null && prenom!.isNotEmpty ? '$nom $prenom' : nom;

  String get libelleAvecZone {
    if (zone == null) return nomComplet;
    final villeNom = zone!.ville?.nom;
    return villeNom != null ? '$nomComplet — ${zone!.nom}, $villeNom' : '$nomComplet — ${zone!.nom}';
  }
}

/// Modèle de vente - SOLUTION 2: Système de compte client centralisé
///
/// IMPORTANT: Le statut de la vente est toujours "terminee" dès sa création.
/// Les dettes sont gérées au niveau du compte client, pas au niveau de la vente.
///
/// - montantPaye: Montant versé lors de cette vente spécifique
/// - montantRestant: Reste à payer pour CETTE vente uniquement (info historique)
/// - statut: Toujours "terminee" (sauf si annulée)
///
/// Pour connaître la dette globale d'un client, consulter son compte client.
@JsonSerializable()
class Sale {
  final int id;
  final String numeroVente;
  final int? clientId;
  final Customer? client;
  final int? vendeurId;
  final SellerSummary? vendeur;
  final int? commercialId;
  final CommercialSummary? commercial;
  final String modePaiement;
  @JsonKey(defaultValue: 0.0)
  final double sousTotal;
  @JsonKey(defaultValue: 0.0)
  final double montantTotal;
  @JsonKey(defaultValue: 0.0)
  final double montantRemise;
  @JsonKey(defaultValue: 0.0)
  final double montantTva;
  final double? tauxTva;
  @JsonKey(defaultValue: 0.0)
  final double montantPaye;
  @JsonKey(defaultValue: 0.0)
  final double montantRestant;
  @JsonKey(defaultValue: 0.0)
  final double avanceUtilisee;
  final String statut;
  @JsonKey(name: 'dateVente', toJson: _dateToJsonLocal, fromJson: _dateFromJsonLocal)
  final DateTime dateCreation;
  final DateTime? dateModification;
  @JsonKey(defaultValue: <SaleDetail>[])
  final List<SaleDetail> details;

  /// true tant que la session de caisse qui a créé la vente est ouverte :
  /// c'est la seule période où la vente peut être annulée ou échangée.
  @JsonKey(name: 'session', fromJson: _sessionOuverteFromJson, toJson: _sessionOuverteToJson)
  final bool sessionOuverte;

  const Sale({
    required this.id,
    required this.numeroVente,
    this.clientId,
    this.client,
    this.vendeurId,
    this.vendeur,
    this.commercialId,
    this.commercial,
    required this.modePaiement,
    required this.sousTotal,
    required this.montantTotal,
    required this.montantRemise,
    this.montantTva = 0.0,
    this.tauxTva,
    required this.montantPaye,
    required this.montantRestant,
    this.avanceUtilisee = 0.0,
    required this.statut,
    required this.dateCreation,
    this.dateModification,
    this.details = const <SaleDetail>[],
    this.sessionOuverte = false,
  });

  factory Sale.fromJson(Map<String, dynamic> json) => _$SaleFromJson(json);
  Map<String, dynamic> toJson() => _$SaleToJson(this);

  static bool _sessionOuverteFromJson(dynamic json) =>
      json is Map && json['isActive'] == true && json['dateFermeture'] == null;

  static Object? _sessionOuverteToJson(bool ouverte) => null;

  // Sérialisation de la date en heure locale (sans conversion UTC)
  static String _dateToJsonLocal(DateTime date) {
    // Format ISO sans conversion UTC: YYYY-MM-DDTHH:mm:ss.mmm
    return '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}T${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}:${date.second.toString().padLeft(2, '0')}.${date.millisecond.toString().padLeft(3, '0')}';
  }

  static DateTime _dateFromJsonLocal(String json) {
    // Le backend (Prisma) sérialise ses DateTime en UTC (suffixe "Z").
    // DateTime.parse respecte ce suffixe et renvoie un DateTime marqué UTC ;
    // sans .toLocal(), lire .hour/.minute dessus affiche l'heure UTC (décalée
    // d'une heure par rapport au fuseau local, WAT = UTC+1). .toLocal() est
    // un no-op si la chaîne ne portait pas de fuseau (déjà locale).
    return DateTime.parse(json).toLocal();
  }

  double get montantFinal => montantTotal;

  /// SOLUTION 2: Cette propriété indique si cette vente spécifique a été payée
  /// Pour la dette globale du client, consulter le compte client
  bool get isCompletelyPaid => montantRestant <= 0;

  bool get isCancelled => statut == 'annulee';
  bool get isCredit => modePaiement == 'credit';

  /// Indique si c'était un paiement partiel pour cette vente
  bool get isPartialPayment => montantPaye > 0 && montantRestant > 0;

  /// Bénéfice de la vente : somme des bénéfices par ligne, moins la remise
  /// globale (déjà déduite une fois, pas répartie entre les lignes).
  /// 0 pour les lignes dont le coût est inconnu (même convention que
  /// `GET /sales/analytics/products` côté backend).
  double get benefice => details.where((d) => !d.annule).fold<double>(0, (acc, d) => acc + d.beneficeLigne) - montantRemise;
}

@JsonSerializable()
class SaleDetail {
  final int id;
  final int venteId;
  final int produitId;
  final ProductSummary? produit;
  @JsonKey(defaultValue: 0)
  final double quantite;
  @JsonKey(defaultValue: 0.0)
  final double prixUnitaire;
  @JsonKey(defaultValue: 0.0)
  final double prixAffiche;
  @JsonKey(defaultValue: 0.0)
  final double remiseAppliquee;
  final String? justificationRemise;
  @JsonKey(name: 'prixTotal', defaultValue: 0.0)
  final double montantLigne;
  @JsonKey(defaultValue: false)
  final bool annule;

  const SaleDetail({
    required this.id,
    required this.venteId,
    required this.produitId,
    this.produit,
    required this.quantite,
    required this.prixUnitaire,
    this.prixAffiche = 0.0,
    this.remiseAppliquee = 0.0,
    this.justificationRemise,
    required this.montantLigne,
    this.annule = false,
  });

  factory SaleDetail.fromJson(Map<String, dynamic> json) => _$SaleDetailFromJson(json);
  Map<String, dynamic> toJson() => _$SaleDetailToJson(this);

  /// Calcule l'économie réalisée par le client
  double get economieClient => remiseAppliquee * quantite;

  /// Calcule le pourcentage de remise appliquée
  double get pourcentageRemise => prixAffiche > 0 ? (remiseAppliquee / prixAffiche * 100) : 0;

  /// Coût unitaire de référence : CUMP en priorité, sinon prix d'achat
  /// (même convention que AccountingService._getProductCump côté rapports).
  double? get coutUnitaire => produit?.cump ?? produit?.prixAchat;

  /// Bénéfice de cette ligne ; 0 si le coût du produit est inconnu (plutôt
  /// que de compter tout le prix de vente comme bénéfice).
  double get beneficeLigne {
    final cout = coutUnitaire;
    if (cout == null || cout <= 0) return 0;
    return (prixUnitaire - cout) * quantite;
  }
}

@JsonSerializable()
class CreateSaleRequest {
  final int? clientId;
  final int? boutiqueId;
  final int? commercialId;
  final String modePaiement;
  final double montantRemise;
  final double montantPaye;

  /// true : l'excédent payé est ajouté au solde du client au lieu d'être rendu
  @JsonKey(defaultValue: false)
  final bool resteVersSolde;
  final double montantTva;
  final double? tauxTva;
  final List<CreateSaleDetailRequest> details;
  @JsonKey(toJson: _dateToJsonLocal, fromJson: _dateFromJsonLocal)
  final DateTime? dateVente;

  const CreateSaleRequest({
    this.clientId,
    this.boutiqueId,
    this.commercialId,
    required this.modePaiement,
    required this.montantRemise,
    required this.montantPaye,
    this.resteVersSolde = false,
    this.montantTva = 0.0,
    this.tauxTva,
    required this.details,
    this.dateVente,
  });

  factory CreateSaleRequest.fromJson(Map<String, dynamic> json) => _$CreateSaleRequestFromJson(json);
  Map<String, dynamic> toJson() => _$CreateSaleRequestToJson(this);

  // Sérialisation de la date en heure locale (sans conversion UTC)
  static String? _dateToJsonLocal(DateTime? date) {
    if (date == null) return null;
    // Format ISO sans conversion UTC: YYYY-MM-DDTHH:mm:ss.mmm
    return '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}T${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}:${date.second.toString().padLeft(2, '0')}.${date.millisecond.toString().padLeft(3, '0')}';
  }

  static DateTime? _dateFromJsonLocal(String? json) {
    if (json == null) return null;
    // Voir Sale._dateFromJsonLocal : le backend renvoie du UTC ("Z"), .toLocal()
    // est nécessaire pour retrouver l'heure locale (no-op si déjà locale).
    return DateTime.parse(json).toLocal();
  }
}

@JsonSerializable()
class CreateSaleDetailRequest {
  final int produitId;
  final double quantite;
  final double prixUnitaire;
  final double prixAffiche;
  @JsonKey(defaultValue: 0.0)
  final double remiseAppliquee;
  final String? justificationRemise;

  const CreateSaleDetailRequest({
    required this.produitId,
    required this.quantite,
    required this.prixUnitaire,
    required this.prixAffiche,
    this.remiseAppliquee = 0.0,
    this.justificationRemise,
  });

  factory CreateSaleDetailRequest.fromJson(Map<String, dynamic> json) => _$CreateSaleDetailRequestFromJson(json);
  Map<String, dynamic> toJson() => _$CreateSaleDetailRequestToJson(this);
}

@JsonSerializable()
class ProductSummary {
  final int id;
  final String nom;
  final String reference;
  @JsonKey(defaultValue: null)
  final double? prixAchat; // Prix d'achat pour calculer les coûts réels
  @JsonKey(defaultValue: null)
  final double? cump; // Coût unitaire moyen pondéré, prioritaire sur prixAchat (voir AccountingService)

  const ProductSummary({
    required this.id,
    required this.nom,
    required this.reference,
    this.prixAchat,
    this.cump,
  });

  factory ProductSummary.fromJson(Map<String, dynamic> json) => _$ProductSummaryFromJson(json);
  Map<String, dynamic> toJson() => _$ProductSummaryToJson(this);
}

// Classe pour le panier de vente (interface utilisateur)
class CartItem {
  final int productId;
  final String productName;
  final String productReference;
  double quantity;
  double unitPrice;
  final double originalPrice; // Prix affiché original
  final double maxDiscountAllowed; // Remise maximale autorisée
  double discountApplied; // Remise appliquée
  String? discountJustification; // Justification de la remise

  CartItem({
    required this.productId,
    required this.productName,
    required this.productReference,
    required this.quantity,
    required this.unitPrice,
    required this.originalPrice,
    this.maxDiscountAllowed = 0.0,
    this.discountApplied = 0.0,
    this.discountJustification,
  });

  /// Montant de la ligne : une quantité décimale est arrondie au FCFA (comme le serveur)
  double get totalPrice {
    final brut = quantity * unitPrice;
    return quantity == quantity.truncateToDouble() ? brut : brut.roundToDouble();
  }
  double get totalSavings => quantity * discountApplied;
  double get finalUnitPrice => originalPrice - discountApplied;
  bool get hasDiscount => discountApplied > 0;
  bool get isDiscountValid => discountApplied <= maxDiscountAllowed;

  CartItem copyWith({
    int? productId,
    String? productName,
    String? productReference,
    double? quantity,
    double? unitPrice,
    double? originalPrice,
    double? maxDiscountAllowed,
    double? discountApplied,
    String? discountJustification,
  }) {
    return CartItem(
      productId: productId ?? this.productId,
      productName: productName ?? this.productName,
      productReference: productReference ?? this.productReference,
      quantity: quantity ?? this.quantity,
      unitPrice: unitPrice ?? this.unitPrice,
      originalPrice: originalPrice ?? this.originalPrice,
      maxDiscountAllowed: maxDiscountAllowed ?? this.maxDiscountAllowed,
      discountApplied: discountApplied ?? this.discountApplied,
      discountJustification: discountJustification ?? this.discountJustification,
    );
  }
}
