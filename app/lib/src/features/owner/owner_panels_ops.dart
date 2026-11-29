import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import 'owner_billing.dart';
import 'owner_form.dart';
import 'owner_panel.dart';

/// OC-3 and OC-4: the web console's operations, runtime and governance pages.

Map<String, String> _same(List<String> values) => {for (final v in values) v: v};

List<OwnerField> _note(AppLocalizations l, PanelRow row) => [OwnerField('note', l.app_ownerReason, optional: true)];

/// An "integration" page: targets with commands sent as `{target_id, action}` or to `/{id}/command`.
OwnerPanel _integration(
  String id,
  IconData icon,
  PanelLabel title, {
  required String path,
  required String command,
  required List<String> actions,
  bool perTarget = false,
  List<PanelSection> extra = const [],
}) =>
    OwnerPanel(
      id,
      icon,
      title,
      path: path,
      sections: [
        PanelSection(
          (l) => l.app_ownerPanelTargets,
          keyPath: const ['targets'],
          commands: [
            for (final action in actions)
              PanelCommand(
                action,
                (l) => _actionLabel(l, action),
                method: 'POST',
                path: perTarget ? '$command/{id}/command' : command,
                confirm: action != 'validate',
                body: (v, row, snapshot) => perTarget ? {'action': action} : {'target_id': row['id'], 'action': action},
              ),
          ],
        ),
        ...extra,
      ],
    );

String _actionLabel(AppLocalizations l, String action) => switch (action) {
      'validate' => l.app_ownerActionValidate,
      'close' => l.app_ownerPanelClose,
      'acknowledge' => l.app_ownerPanelAcknowledge,
      'recover' => l.app_ownerPanelRecover,
      'synchronize' => l.app_ownerPanelSynchronize,
      _ => action,
    };

final ownerOpsPanels = <OwnerPanel>[
  // Live platform metrics and events (web /owner/realtime).
  OwnerPanel('realtime', Icons.speed_outlined, (l) => l.app_ownerDomainRealtime, path: '/owner/realtime', sections: [
    PanelSection((l) => l.app_ownerPanelMetrics, keyPath: const ['metrics'], titleKeys: const ['label', 'id']),
    PanelSection((l) => l.app_ownerPanelEvents, keyPath: const ['events'], titleKeys: const ['message', 'source']),
  ]),

  // Who did what, when (web /owner/timeline).
  OwnerPanel('timeline', Icons.timeline_outlined, (l) => l.app_ownerDomainTimeline, path: '/owner/timeline', sections: [
    PanelSection((l) => l.app_ownerPanelEvents, keyPath: const ['events'], titleKeys: const ['action', 'target', 'id']),
  ]),

  // Users, organizations and projects: create, update, suspend, ban, restore, delete (web /owner/operations).
  OwnerPanel(
    'operations',
    Icons.manage_accounts_outlined,
    (l) => l.app_ownerDomainOperations,
    path: '/owner/runtime',
    commands: [
      PanelCommand(
        'create-user',
        (l) => l.app_ownerPanelCreateUser,
        method: 'POST',
        path: '/owner/operations',
        prefetch: '/owner/resources/access',
        fields: (l, row) => [
          OwnerField('name', l.app_ownerPanelName, minLength: 2),
          OwnerField('email', l.auth_email, pattern: RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')),
          OwnerField('password', l.auth_password, kind: OwnerFieldKind.secret, minLength: 12),
          OwnerField('organization_id', l.app_ownerDomainOrganizations,
              kind: OwnerFieldKind.choice,
              options: {for (final o in row.rows('organizations')) o.text('id'): o.text('name')}),
          OwnerField('role_id', l.app_ownerPanelRole,
              kind: OwnerFieldKind.choice,
              options: {
                for (final r in row.rows('items'))
                  if (r['status'] != 'suspended') r.text('id'): r.text('name').isEmpty ? r.text('id') : r.text('name'),
              }),
        ],
        body: (v, row, snapshot) => {'entity': 'user', 'operation': 'create', 'payload': v},
        result: (answer) => answer.text('message'),
      ),
      PanelCommand(
        'create-organization',
        (l) => l.app_ownerPanelCreateOrganization,
        method: 'POST',
        path: '/owner/operations',
        fields: (l, row) => [
          OwnerField('name', l.app_ownerPanelName, minLength: 2),
          OwnerField('plan', l.app_ownerBillingPlan, initial: 'enterprise'),
        ],
        body: (v, row, snapshot) => {'entity': 'organization', 'operation': 'create', 'payload': v},
      ),
      PanelCommand(
        'create-project',
        (l) => l.app_ownerPanelCreateProject,
        method: 'POST',
        path: '/owner/operations',
        fields: (l, row) => [
          OwnerField('name', l.app_ownerPanelName, minLength: 2),
          OwnerField('description', l.app_ownerBillingDescription, optional: true),
          OwnerField('priority', l.app_ownerPanelPriority,
              kind: OwnerFieldKind.choice, initial: 'medium', options: _same(const ['low', 'medium', 'high', 'critical'])),
          OwnerField('organization_id', l.app_ownerDomainOrganizations,
              kind: OwnerFieldKind.choice,
              options: {for (final o in row.rows('organizations')) o.text('id'): o.text('name')}),
        ],
        body: (v, row, snapshot) => {'entity': 'project', 'operation': 'create', 'payload': v},
      ),
    ],
    sections: [
      PanelSection((l) => l.app_ownerPanelUsers, keyPath: const ['users'], titleKeys: const ['email', 'name'], commands: [
        PanelCommand(
          'rename',
          (l) => l.app_ownerPanelRename,
          method: 'POST',
          path: '/owner/operations',
          fields: (l, row) => [OwnerField('name', l.app_ownerPanelName, minLength: 2, initial: row.text('name'))],
          body: (v, row, snapshot) => {'entity': 'user', 'operation': 'update', 'id': row['id'], 'payload': v},
        ),
        ..._lifecycle('user', banned: true),
      ]),
      PanelSection((l) => l.app_ownerDomainOrganizations, keyPath: const ['organizations'], commands: [
        PanelCommand(
          'update',
          (l) => l.app_ownerPanelRename,
          method: 'POST',
          path: '/owner/operations',
          fields: (l, row) => [
            OwnerField('name', l.app_ownerPanelName, minLength: 2, initial: row.text('name')),
            OwnerField('plan', l.app_ownerBillingPlan, optional: true),
          ],
          body: (v, row, snapshot) => {'entity': 'organization', 'operation': 'update', 'id': row['id'], 'payload': v},
        ),
        ..._lifecycle('organization'),
      ]),
      PanelSection((l) => l.app_ownerDomainProjects, keyPath: const ['projects'], commands: [
        PanelCommand(
          'update',
          (l) => l.app_ownerPanelRename,
          method: 'POST',
          path: '/owner/operations',
          fields: (l, row) => [
            OwnerField('name', l.app_ownerPanelName, minLength: 2, initial: row.text('name')),
            OwnerField('description', l.app_ownerBillingDescription, optional: true),
            OwnerField('priority', l.app_ownerPanelPriority,
                kind: OwnerFieldKind.choice, initial: 'medium', options: _same(const ['low', 'medium', 'high', 'critical'])),
          ],
          body: (v, row, snapshot) => {'entity': 'project', 'operation': 'update', 'id': row['id'], 'payload': v},
        ),
        ..._lifecycle('project'),
      ]),
    ],
  ),

  // Business intelligence (web /owner/executive-bi).
  OwnerPanel('executive-bi', Icons.query_stats_outlined, (l) => l.app_ownerDomainExecutiveBi, path: '/owner/executive', sections: [
    PanelSection((l) => l.app_ownerPanelMetrics, keyPath: const ['metrics'], titleKeys: const ['label', 'name', 'id']),
    PanelSection((l) => l.app_ownerPanelInsights, keyPath: const ['insights'], titleKeys: const ['title', 'message', 'id']),
  ]),

  // Live approval queue with a reason (web /owner/approvals-live).
  OwnerPanel('approvals-live', Icons.how_to_vote_outlined, (l) => l.app_ownerDomainApprovalsLive, path: '/owner/approvals', sections: [
    PanelSection((l) => l.app_ownerDomainApprovals, keyPath: const ['approvals'], commands: [
      for (final status in ['approved', 'rejected', 'changes_requested'])
        PanelCommand(
          status,
          (l) => switch (status) {
            'approved' => l.app_ownerActionApprove,
            'rejected' => l.app_ownerActionReject,
            _ => l.app_ownerPanelRequestChanges,
          },
          method: 'PATCH',
          path: '/owner/approvals/{id}',
          when: (row) => row['status'] == 'pending',
          fields: (l, row) => [OwnerField('reason', l.app_ownerReason, minLength: 2)],
          body: (v, row, snapshot) => {'status': status, 'reason': v['reason']},
        ),
    ]),
  ]),

  // Governance bodies, policies and decisions (web /owner/governance).
  OwnerPanel(
    'governance-live',
    Icons.account_balance_outlined,
    (l) => l.app_ownerDomainGovernanceLive,
    path: '/owner/governance/overview',
    commands: [
      PanelCommand(
        'body',
        (l) => l.app_ownerPanelNewBody,
        method: 'POST',
        path: '/governance/bodies',
        fields: (l, row) => [
          OwnerField('name', l.app_ownerPanelName, minLength: 2),
          OwnerField('kind', l.app_ownerPanelKind,
              kind: OwnerFieldKind.choice,
              initial: 'committee',
              options: _same(const ['council', 'ministry', 'committee', 'department', 'board'])),
          OwnerField('quorum', l.app_ownerPanelQuorum, kind: OwnerFieldKind.integer, initial: '1'),
          OwnerField('charter', l.app_ownerPanelCharter, optional: true),
          OwnerField('jurisdiction', l.app_ownerPanelJurisdiction, optional: true),
        ],
      ),
      PanelCommand(
        'policy',
        (l) => l.app_ownerPanelNewPolicy,
        method: 'POST',
        path: '/governance/policies',
        fields: (l, row) => [
          OwnerField('code', l.app_ownerBillingCode, minLength: 2),
          OwnerField('title', l.app_ownerPanelName, minLength: 2),
          OwnerField('description', l.app_ownerBillingDescription, optional: true),
          OwnerField('scope', l.app_ownerPanelScope, initial: 'platform'),
          OwnerField('enforcement', l.app_ownerPanelEnforcement,
              kind: OwnerFieldKind.choice,
              initial: 'mandatory',
              options: _same(const ['mandatory', 'advisory', 'informational'])),
        ],
      ),
      PanelCommand(
        'decision',
        (l) => l.app_ownerPanelNewDecision,
        method: 'POST',
        path: '/governance/decisions',
        fields: (l, row) => [
          OwnerField('title', l.app_ownerPanelName, minLength: 2),
          OwnerField('rationale', l.app_ownerReason, optional: true),
        ],
      ),
    ],
    sections: [
      PanelSection((l) => l.app_ownerPanelBodies, path: '/governance/bodies', list: true),
      PanelSection((l) => l.app_ownerPanelPolicies, path: '/governance/policies', list: true, titleKeys: const ['title', 'code'], commands: [
        PanelCommand('submit', (l) => l.app_ownerPanelSubmit,
            method: 'POST', path: '/governance/policies/{id}/submit', confirm: true),
        PanelCommand('retire', (l) => l.app_ownerActionRetire,
            method: 'POST', path: '/governance/policies/{id}/retire', confirm: true),
      ]),
      PanelSection((l) => l.app_ownerPanelDecisions, path: '/governance/decisions', list: true, commands: [
        PanelCommand('submit', (l) => l.app_ownerPanelSubmit,
            method: 'POST', path: '/governance/decisions/{id}/submit', confirm: true),
      ]),
    ],
  ),

  // Compliance controls: attest and record evidence (web /owner/compliance-runtime).
  OwnerPanel('compliance-runtime', Icons.rule_folder_outlined, (l) => l.app_ownerDomainComplianceRuntime,
      path: '/owner/compliance-controls',
      list: true,
      sections: [
        PanelSection((l) => l.app_ownerDomainCompliance, keyPath: const ['items'], titleKeys: const ['control', 'framework', 'id'], commands: [
          PanelCommand('attest', (l) => l.app_ownerPanelAttest,
              method: 'POST', path: '/owner/compliance-controls/{id}/attest', confirm: true),
          PanelCommand(
            'evidence',
            (l) => l.app_ownerPanelRecordEvidence,
            method: 'POST',
            path: '/owner/resources/compliance/{id}/actions',
            fields: (l, row) => [OwnerField('reference', l.app_ownerPanelEvidenceReference, minLength: 2)],
            body: (v, row, snapshot) => {'action': 'record-evidence', 'payload': {'reference': v['reference']}},
          ),
        ]),
      ]),

  // Release candidates: approve or reject, record deployment or rollback evidence.
  OwnerPanel('release-governance', Icons.new_releases_outlined, (l) => l.app_ownerDomainReleaseGovernance,
      path: '/owner/releases',
      list: true,
      sections: [
        PanelSection((l) => l.app_ownerPanelReleases, keyPath: const ['items'], titleKeys: const ['version', 'id'], commands: [
          for (final decision in ['approve', 'reject'])
            PanelCommand(
              decision,
              (l) => decision == 'approve' ? l.app_ownerActionApprove : l.app_ownerActionReject,
              method: 'POST',
              path: '/owner/releases/{id}/decision',
              when: (row) => row['closed'] != true,
              fields: _note,
              body: (v, row, snapshot) => {'decision': decision, 'note': v['note'] ?? ''},
            ),
          PanelCommand(
            'evidence',
            (l) => l.app_ownerPanelRecordEvidence,
            method: 'POST',
            path: '/owner/releases/{id}/evidence',
            fields: (l, row) => [
              OwnerField('event', l.app_ownerPanelEvent,
                  kind: OwnerFieldKind.choice, initial: 'deployment', options: _same(const ['deployment', 'rollback'])),
              OwnerField('commit', l.app_ownerPanelCommit, pattern: RegExp(r'^[0-9a-f]{7,40}$')),
              OwnerField('digests', l.app_ownerPanelDigests, pattern: RegExp(r'^[a-z0-9._-]+=sha256:[0-9a-f]{64}(\s*,\s*[a-z0-9._-]+=sha256:[0-9a-f]{64})*$')),
              OwnerField('note', l.app_ownerReason, optional: true),
            ],
            body: (v, row, snapshot) => {
              'event': v['event'],
              'commit': v['commit'],
              'image_digests': {
                for (final pair in '${v['digests']}'.split(','))
                  pair.split('=').first.trim(): pair.substring(pair.indexOf('=') + 1).trim(),
              },
              'validated': true,
              if (v['note'] != null) 'note': v['note'],
            },
          ),
        ]),
      ]),

  // External activation gates: submit evidence and review it (web /owner/external-activation).
  OwnerPanel('external-activation', Icons.verified_user_outlined, (l) => l.app_ownerDomainExternalActivation,
      path: '/owner/external-activation',
      sections: [
        PanelSection((l) => l.app_ownerPanelCounts, keyPath: const ['counts']),
        PanelSection((l) => l.app_ownerPanelGates, keyPath: const ['gates'], titleKeys: const ['gate_id'], commands: [
          PanelCommand(
            'submit',
            (l) => l.app_ownerPanelSubmitEvidence,
            method: 'POST',
            path: '/owner/external-activation/{gate_id}/evidence',
            when: (row) => row['owner_evidence_reviewable'] == true,
            fields: (l, row) => [
              OwnerField('evidence_reference', l.app_ownerPanelEvidenceReference, minLength: 2),
              OwnerField('evidence_sha256', 'SHA-256', pattern: RegExp(r'^[0-9a-f]{64}$')),
              OwnerField('issuer', l.app_ownerPanelIssuer, minLength: 2),
              OwnerField('expires_at', l.app_ownerBillingExpires, kind: OwnerFieldKind.date, optional: true),
              OwnerField('notes', l.app_ownerReason, optional: true),
            ],
          ),
          for (final decision in ['accepted', 'rejected', 'revoked'])
            PanelCommand(
              decision,
              (l) => switch (decision) {
                'accepted' => l.app_ownerActionApprove,
                'rejected' => l.app_ownerActionReject,
                _ => l.app_ownerActionRevoke,
              },
              method: 'PUT',
              path: '/owner/external-activation/{gate_id}/evidence/review',
              when: (row) => row['owner_evidence'] is Map,
              fields: _note,
              body: (v, row, snapshot) => {'decision': decision, 'review_note': v['note'] ?? ''},
            ),
        ]),
      ]),

  // Completion tracking (web /owner/finalization and /owner/completion).
  OwnerPanel('finalization', Icons.flag_outlined, (l) => l.app_ownerDomainFinalization, path: '/owner/finalization', sections: [
    PanelSection((l) => l.app_ownerPanelSummary, keyPath: const []),
    PanelSection((l) => l.app_ownerPanelBatches, keyPath: const ['batches'], titleKeys: const ['title', 'name', 'id']),
  ]),

  _integration('final-platform-integration', Icons.hub_outlined, (l) => l.app_ownerDomainFinalIntegration,
      path: '/owner/final-platform-integration',
      command: '/owner/final-platform-integration/command',
      actions: const ['validate', 'close']),
  _integration('production-runtime', Icons.dns_outlined, (l) => l.app_ownerDomainProductionRuntime,
      path: '/owner/production-runtime',
      command: '/owner/production-runtime/command',
      actions: const ['validate'],
      extra: [
        PanelSection((l) => l.app_ownerPanelExecutionFabric, path: '/owner/production-runtime/project-execution-fabric'),
      ]),
  _integration('security-integration', Icons.shield_outlined, (l) => l.app_ownerDomainSecurityIntegration,
      path: '/owner/security-integration',
      command: '/owner/security-integration',
      actions: const ['validate', 'acknowledge'],
      perTarget: true),
  _integration('operations-integration', Icons.settings_suggest_outlined, (l) => l.app_ownerDomainOperationsIntegration,
      path: '/owner/operations-integration',
      command: '/owner/operations-integration',
      actions: const ['validate', 'recover', 'synchronize'],
      perTarget: true),
  _integration('platform-integration', Icons.cable_outlined, (l) => l.app_ownerDomainPlatformIntegration,
      path: '/owner/platform-integration/snapshot',
      command: '/owner/platform-integration/command',
      actions: const ['validate']),
];

List<PanelCommand> _lifecycle(String entity, {bool banned = false}) => [
      PanelCommand('suspend', (l) => l.app_ownerActionSuspend,
          method: 'POST',
          path: '/owner/operations',
          confirm: true,
          when: (row) => row['status'] != 'suspended' && row['status'] != 'banned',
          body: (v, row, snapshot) => {'entity': entity, 'operation': 'suspend', 'id': row['id']}),
      if (banned)
        PanelCommand(
          'ban',
          (l) => l.app_ownerPanelBan,
          method: 'POST',
          path: '/owner/operations',
          when: (row) => row['status'] != 'banned',
          fields: (l, row) => [OwnerField('reason', l.app_ownerReason, minLength: 2)],
          body: (v, row, snapshot) => {'entity': entity, 'operation': 'ban', 'id': row['id'], 'payload': v},
        ),
      PanelCommand('restore', (l) => l.app_ownerActionRestore,
          method: 'POST',
          path: '/owner/operations',
          confirm: true,
          when: (row) => const {'suspended', 'banned', 'inactive', 'restricted'}.contains(row['status']),
          body: (v, row, snapshot) => {'entity': entity, 'operation': 'restore', 'id': row['id']}),
      PanelCommand('delete', (l) => l.app_ownerPanelDelete,
          method: 'POST',
          path: '/owner/operations',
          confirm: true,
          body: (v, row, snapshot) => {'entity': entity, 'operation': 'delete', 'id': row['id']}),
    ];
