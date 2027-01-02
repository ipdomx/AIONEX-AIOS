import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../core/api/api_client.dart';
import 'owner_session.dart';

/// A command the backend accepts for a domain (control_plane._apply_live_action).
@immutable
class OwnerAction {
  const OwnerAction(this.id, this._label, {this.asksReason = false});
  final String id;
  final String Function(AppLocalizations) _label;
  final bool asksReason;
  String label(AppLocalizations l) => _label(l);
}

/// One `/owner/resources/{id}` collection, the same list the web console shows.
@immutable
class OwnerDomain {
  const OwnerDomain(this.id, this.icon, this._title, [this.actions = const []]);
  final String id;
  final IconData icon;
  final String Function(AppLocalizations) _title;
  final List<OwnerAction> actions;
  String title(AppLocalizations l) => _title(l);
}

OwnerAction _a(String id, String Function(AppLocalizations) label, {bool reason = false}) =>
    OwnerAction(id, label, asksReason: reason);

final ownerDomains = <OwnerDomain>[
  OwnerDomain('dashboard', Icons.dashboard_outlined, (l) => l.app_ownerDomainDashboard),
  OwnerDomain('tasks', Icons.task_alt_outlined, (l) => l.app_ownerDomainTasks),
  OwnerDomain('workflows', Icons.account_tree_outlined, (l) => l.app_ownerDomainWorkflows),
  OwnerDomain('reports', Icons.summarize_outlined, (l) => l.app_ownerDomainReports),
  OwnerDomain('meetings', Icons.groups_outlined, (l) => l.app_ownerDomainMeetings),
  OwnerDomain('workforce', Icons.engineering_outlined, (l) => l.app_ownerDomainWorkforce),
  OwnerDomain('workforce-academy', Icons.school_outlined, (l) => l.app_ownerDomainWorkforceAcademy),
  OwnerDomain('knowledge', Icons.menu_book_outlined, (l) => l.app_ownerDomainKnowledge),
  OwnerDomain('professional', Icons.medical_services_outlined, (l) => l.app_ownerDomainProfessional),
  OwnerDomain('identity', Icons.badge_outlined, (l) => l.app_ownerDomainIdentity),
  OwnerDomain('ai-runtime', Icons.smart_toy_outlined, (l) => l.app_ownerDomainAiRuntime),
  OwnerDomain('studio-runtime', Icons.movie_creation_outlined, (l) => l.app_ownerDomainStudioRuntime),
  OwnerDomain('infrastructure', Icons.storage_outlined, (l) => l.app_ownerDomainInfrastructure),
  OwnerDomain('monitoring', Icons.monitor_heart_outlined, (l) => l.app_ownerDomainMonitoring),
  OwnerDomain('security', Icons.gpp_maybe_outlined, (l) => l.app_ownerDomainSecurity),
  OwnerDomain('my-account', Icons.manage_accounts_outlined, (l) => l.app_ownerDomainMyAccount),
  OwnerDomain('executive', Icons.insights_outlined, (l) => l.app_ownerDomainExecutive, [
    _a('review', (l) => l.app_ownerActionReview),
  ]),
  OwnerDomain('approvals', Icons.fact_check_outlined, (l) => l.app_ownerDomainApprovals, [
    _a('approve', (l) => l.app_ownerActionApprove, reason: true),
    _a('reject', (l) => l.app_ownerActionReject, reason: true),
  ]),
  OwnerDomain('organizations', Icons.apartment_outlined, (l) => l.app_ownerDomainOrganizations, [
    _a('restrict', (l) => l.app_ownerActionRestrict, reason: true),
    _a('suspend', (l) => l.app_ownerActionSuspend, reason: true),
    _a('restore', (l) => l.app_ownerActionRestore, reason: true),
  ]),
  OwnerDomain('access', Icons.admin_panel_settings_outlined, (l) => l.app_ownerDomainAccess, [
    _a('suspend', (l) => l.app_ownerActionSuspend, reason: true),
    _a('restore', (l) => l.app_ownerActionRestore, reason: true),
  ]),
  OwnerDomain('staff', Icons.smart_toy_outlined, (l) => l.app_ownerDomainStaff, [
    _a('supervision', (l) => l.app_ownerActionSupervise, reason: true),
    _a('training', (l) => l.app_ownerActionRetrain, reason: true),
    _a('promotion', (l) => l.app_ownerActionPromote, reason: true),
    _a('suspension', (l) => l.app_ownerActionSuspend, reason: true),
    _a('restore', (l) => l.app_ownerActionRestore, reason: true),
    _a('retirement', (l) => l.app_ownerActionRetire, reason: true),
  ]),
  OwnerDomain('projects', Icons.folder_outlined, (l) => l.app_ownerDomainProjects, [
    _a('validate', (l) => l.app_ownerActionValidate),
    _a('pause', (l) => l.app_ownerActionPause, reason: true),
    _a('resume', (l) => l.app_ownerActionResume, reason: true),
    _a('approve', (l) => l.app_ownerActionApprove, reason: true),
    _a('archive', (l) => l.app_ownerActionArchive, reason: true),
    _a('cancel', (l) => l.app_ownerActionCancel, reason: true),
  ]),
  OwnerDomain('global-command', Icons.hub_outlined, (l) => l.app_ownerDomainGlobalCommand, [
    _a('validate', (l) => l.app_ownerActionValidate),
    _a('pause', (l) => l.app_ownerActionPause, reason: true),
    _a('resume', (l) => l.app_ownerActionResume, reason: true),
    _a('activate', (l) => l.app_ownerActionActivate, reason: true),
    _a('offline', (l) => l.app_ownerActionOffline, reason: true),
  ]),
  OwnerDomain('health', Icons.monitor_heart_outlined, (l) => l.app_ownerDomainHealth, [
    _a('refresh', (l) => l.app_ownerActionRefresh),
    _a('validate', (l) => l.app_ownerActionValidate),
  ]),
  OwnerDomain('incidents', Icons.report_outlined, (l) => l.app_ownerDomainIncidents, [
    _a('investigate', (l) => l.app_ownerActionInvestigate, reason: true),
    _a('escalate', (l) => l.app_ownerActionEscalate, reason: true),
    _a('resolve', (l) => l.app_ownerActionResolve, reason: true),
  ]),
  OwnerDomain('services', Icons.tune_outlined, (l) => l.app_ownerDomainServices, [
    _a('toggle', (l) => l.app_ownerActionToggle, reason: true),
  ]),
  OwnerDomain('integrations', Icons.extension_outlined, (l) => l.app_ownerDomainIntegrations, [
    _a('health-check', (l) => l.app_ownerActionHealthCheck),
    _a('toggle', (l) => l.app_ownerActionToggle, reason: true),
  ]),
  OwnerDomain('communications', Icons.forum_outlined, (l) => l.app_ownerDomainCommunications, [
    _a('send-test', (l) => l.app_ownerActionSendTest),
    _a('toggle', (l) => l.app_ownerActionToggle, reason: true),
  ]),
  OwnerDomain('three-d', Icons.view_in_ar_outlined, (l) => l.app_ownerDomainThreeD),
  OwnerDomain('identity-media', Icons.face_retouching_natural_outlined, (l) => l.app_ownerDomainIdentityMedia),
  OwnerDomain('studio-governance', Icons.palette_outlined, (l) => l.app_ownerDomainStudioGovernance),
  OwnerDomain('security-lab', Icons.security_outlined, (l) => l.app_ownerDomainSecurityLab),
  OwnerDomain('project-ai', Icons.psychology_outlined, (l) => l.app_ownerDomainProjectAi),
  OwnerDomain('conversation-governance', Icons.forum_outlined, (l) => l.app_ownerDomainConversationGovernance),
  OwnerDomain('mobile-delivery', Icons.phone_iphone_outlined, (l) => l.app_ownerDomainMobileDelivery),
  OwnerDomain('realtime', Icons.speed_outlined, (l) => l.app_ownerDomainRealtime),
  OwnerDomain('timeline', Icons.timeline_outlined, (l) => l.app_ownerDomainTimeline),
  OwnerDomain('operations', Icons.manage_accounts_outlined, (l) => l.app_ownerDomainOperations),
  OwnerDomain('executive-bi', Icons.query_stats_outlined, (l) => l.app_ownerDomainExecutiveBi),
  OwnerDomain('approvals-live', Icons.how_to_vote_outlined, (l) => l.app_ownerDomainApprovalsLive),
  OwnerDomain('governance-live', Icons.account_balance_outlined, (l) => l.app_ownerDomainGovernanceLive),
  OwnerDomain('compliance-runtime', Icons.rule_folder_outlined, (l) => l.app_ownerDomainComplianceRuntime),
  OwnerDomain('release-governance', Icons.new_releases_outlined, (l) => l.app_ownerDomainReleaseGovernance),
  OwnerDomain('external-activation', Icons.verified_user_outlined, (l) => l.app_ownerDomainExternalActivation),
  OwnerDomain('finalization', Icons.flag_outlined, (l) => l.app_ownerDomainFinalization),
  OwnerDomain('final-platform-integration', Icons.hub_outlined, (l) => l.app_ownerDomainFinalIntegration),
  OwnerDomain('production-runtime', Icons.dns_outlined, (l) => l.app_ownerDomainProductionRuntime),
  OwnerDomain('security-integration', Icons.shield_outlined, (l) => l.app_ownerDomainSecurityIntegration),
  OwnerDomain('operations-integration', Icons.settings_suggest_outlined, (l) => l.app_ownerDomainOperationsIntegration),
  OwnerDomain('platform-integration', Icons.cable_outlined, (l) => l.app_ownerDomainPlatformIntegration),
  OwnerDomain('portal', Icons.web_outlined, (l) => l.app_ownerDomainPortal),
  OwnerDomain('support', Icons.support_agent_outlined, (l) => l.app_ownerDomainSupport),
  OwnerDomain('delivery', Icons.outbox_outlined, (l) => l.app_ownerDomainDelivery),
  OwnerDomain('notification-rules', Icons.rule_outlined, (l) => l.app_ownerDomainNotificationRules),
  OwnerDomain('notifications', Icons.notifications_outlined, (l) => l.app_ownerDomainNotifications, [
    _a('mark-all-read', (l) => l.app_ownerActionMarkAllRead),
  ]),
  OwnerDomain('recovery', Icons.backup_outlined, (l) => l.app_ownerDomainRecovery, [
    _a('create-backup', (l) => l.app_ownerActionCreateBackup, reason: true),
    _a('validate-restore', (l) => l.app_ownerActionValidateRestore, reason: true),
    _a('dr-drill', (l) => l.app_ownerActionDrDrill, reason: true),
  ]),
  OwnerDomain('release', Icons.rocket_launch_outlined, (l) => l.app_ownerDomainRelease, [
    _a('validate', (l) => l.app_ownerActionValidate),
    _a('approve', (l) => l.app_ownerActionApprove, reason: true),
    _a('reject', (l) => l.app_ownerActionReject, reason: true),
  ]),
  OwnerDomain('policies', Icons.policy_outlined, (l) => l.app_ownerDomainPolicies, [
    _a('activate', (l) => l.app_ownerActionActivate, reason: true),
    _a('pause', (l) => l.app_ownerActionPause, reason: true),
  ]),
  OwnerDomain('compliance', Icons.verified_outlined, (l) => l.app_ownerDomainCompliance),
  OwnerDomain('secrets', Icons.key_outlined, (l) => l.app_ownerDomainSecrets, [
    _a('rotate', (l) => l.app_ownerActionRotate, reason: true),
    _a('revoke', (l) => l.app_ownerActionRevoke, reason: true),
  ]),
  OwnerDomain('system-map', Icons.account_tree_outlined, (l) => l.app_ownerDomainSystemMap, [
    _a('refresh', (l) => l.app_ownerActionRefresh),
  ]),
  OwnerDomain('audit', Icons.history_outlined, (l) => l.app_ownerDomainAudit, [
    _a('review', (l) => l.app_ownerActionReview),
  ]),
  OwnerDomain('costs', Icons.savings_outlined, (l) => l.app_ownerDomainCosts),
  OwnerDomain('billing', Icons.receipt_long_outlined, (l) => l.app_ownerDomainBilling),
  OwnerDomain('governance', Icons.gavel_outlined, (l) => l.app_ownerDomainGovernance, [
    _a('approve', (l) => l.app_ownerActionApprove, reason: true),
    _a('reject', (l) => l.app_ownerActionReject, reason: true),
  ]),
];

/// Owner domains that open a dedicated screen instead of the generic list.
final ownerDomainScreens = {
  'billing': '/owner/billing',
  'portal': '/owner/portal',
  for (final id in const [
    'three-d',
    'identity-media',
    'studio-governance',
    'security-lab',
    'project-ai',
    'conversation-governance',
    'mobile-delivery',
    'dashboard',
    'tasks',
    'workflows',
    'reports',
    'meetings',
    'workforce',
    'workforce-academy',
    'knowledge',
    'professional',
    'identity',
    'ai-runtime',
    'studio-runtime',
    'infrastructure',
    'monitoring',
    'security',
    'my-account',
    'realtime',
    'timeline',
    'operations',
    'executive-bi',
    'approvals-live',
    'governance-live',
    'compliance-runtime',
    'release-governance',
    'external-activation',
    'finalization',
    'final-platform-integration',
    'production-runtime',
    'security-integration',
    'operations-integration',
    'platform-integration',
  ])
    id: '/owner/p/$id',
  'support': '/owner/support',
  'delivery': '/owner/communications',
  'notification-rules': '/owner/notification-rules',
};

OwnerDomain? ownerDomainById(String id) => ownerDomains.where((d) => d.id == id).firstOrNull;

/// One row of a collection. Domains return different shapes, so the screen shows
/// a title, a status and every other scalar field as text.
@immutable
class OwnerItem {
  const OwnerItem({required this.id, required this.title, required this.status, required this.fields});
  final String id;
  final String title;
  final String? status;
  final List<MapEntry<String, String>> fields;

  static const _titleKeys = ['name', 'title', 'label', 'event', 'action', 'service', 'email'];

  factory OwnerItem.fromJson(Map<String, Object?> json) {
    String? str(Object? v) => v == null ? null : (v is String ? v : v.toString());
    final id = str(json['id']) ?? str(json['resource_id']) ?? '';
    final title = _titleKeys.map((k) => str(json[k])).firstWhere((v) => v != null && v.isNotEmpty, orElse: () => id)!;
    final fields = <MapEntry<String, String>>[
      for (final e in json.entries)
        if (e.key != 'id' && e.key != 'status' && e.value != null && e.value is! Map && e.value is! List)
          MapEntry(e.key, str(e.value)!),
    ];
    return OwnerItem(id: id, title: title, status: str(json['status']), fields: fields);
  }
}

@immutable
class OwnerCollection {
  const OwnerCollection({required this.items, this.generatedAt});
  final List<OwnerItem> items;
  final DateTime? generatedAt;

  factory OwnerCollection.fromJson(Map<String, Object?> json) => OwnerCollection(
        items: [
          for (final row in (json['items'] as List? ?? const []))
            if (row is Map) OwnerItem.fromJson(row.cast<String, Object?>()),
        ],
        generatedAt: DateTime.tryParse((json['generatedAt'] as String?) ?? ''),
      );
}

class OwnerResourcesRepository {
  OwnerResourcesRepository(this._api);
  final ApiClient _api;

  Future<OwnerCollection> list(String domain) async =>
      OwnerCollection.fromJson(await _api.getJson('/owner/resources/${Uri.encodeComponent(domain)}'));

  Future<OwnerCollection> act(String domain, String id, String action, {String reason = ''}) async =>
      OwnerCollection.fromJson(await _api.postJson(
        '/owner/resources/${Uri.encodeComponent(domain)}/${Uri.encodeComponent(id)}/actions',
        body: {'action': action, 'payload': {if (reason.isNotEmpty) 'reason': reason}},
        retry: false,
      ));
}

final ownerResourcesRepositoryProvider =
    Provider<OwnerResourcesRepository>((ref) => OwnerResourcesRepository(ref.watch(ownerApiClientProvider)));

final ownerResourcesProvider = FutureProvider.autoDispose.family<OwnerCollection, String>(
  (ref, domain) => ref.watch(ownerResourcesRepositoryProvider).list(domain),
);
