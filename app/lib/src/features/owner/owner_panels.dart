import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import 'owner_billing.dart';
import 'owner_form.dart';
import 'owner_panel.dart';
import 'owner_panels_ops.dart';
import 'owner_panels_workspace.dart';

/// OC-2: the web console's studio and AI governance pages, as owner panels.

const _identityOperations = [
  'voice_clone',
  'voice_transform',
  'face_reenactment',
  'face_swap',
  'talking_head',
  'lip_sync',
  'avatar_generation',
];

Map<String, String> _same(List<String> values) => {for (final v in values) v: v};

List<OwnerField> _reason(AppLocalizations l, PanelRow row) =>
    [OwnerField('note', l.app_ownerReason, optional: true)];

final ownerPanels = <OwnerPanel>[
  // 3D generation: policy, spend, jobs and the provider circuit (web /owner/3d).
  OwnerPanel(
    'three-d',
    Icons.view_in_ar_outlined,
    (l) => l.app_ownerDomainThreeD,
    path: '/owner/3d',
    commands: [
      PanelCommand.policy('policy', (l) => l.app_ownerPanelEditPolicy,
          method: 'PATCH', path: '/owner/3d', policy: (row, snapshot) => snapshot.child('policy')),
      PanelCommand('reset-circuit', (l) => l.app_ownerPanelResetCircuit,
          method: 'POST', path: '/owner/3d/circuit/reset', confirm: true),
      PanelCommand('cleanup', (l) => l.app_ownerPanelCleanup, method: 'POST', path: '/owner/3d/cleanup', confirm: true),
    ],
    sections: [
      PanelSection((l) => l.app_ownerPanelJobs, keyPath: ['operations', 'jobs']),
      PanelSection((l) => l.app_ownerPanelSpend, keyPath: ['operations', 'spend']),
      PanelSection((l) => l.app_ownerPanelCircuit, keyPath: ['operations', 'circuit']),
      PanelSection((l) => l.app_ownerPanelProviders, keyPath: ['operations', 'provider_circuits']),
      PanelSection((l) => l.app_ownerPanelPolicy, keyPath: ['policy']),
    ],
  ),

  // Real-identity media (voice clone, face swap…): per-user grants and the review queue.
  OwnerPanel(
    'identity-media',
    Icons.face_retouching_natural_outlined,
    (l) => l.app_ownerDomainIdentityMedia,
    path: '/owner/identity-media',
    sections: [
      PanelSection(
        (l) => l.app_ownerPanelPendingRequests,
        keyPath: ['pending_requests'],
        titleKeys: ['user_email', 'operation', 'request_id'],
        commands: [
          for (final decision in ['approved', 'denied', 'revoked'])
            PanelCommand(
              decision,
              (l) => switch (decision) {
                'approved' => l.app_ownerActionApprove,
                'denied' => l.app_ownerActionReject,
                _ => l.app_ownerActionRevoke,
              },
              method: 'PUT',
              path: '/owner/identity-media/requests/{request_id}',
              fields: _reason,
              body: (v, row, snapshot) => {'decision': decision, 'review_note': v['note'] ?? ''},
            ),
        ],
      ),
      PanelSection(
        (l) => l.app_ownerPanelAccess,
        keyPath: ['access'],
        titleKeys: ['user_email', 'user_name', 'user_id'],
        commands: [
          PanelCommand('clear', (l) => l.app_ownerPanelClear,
              method: 'DELETE', path: '/owner/identity-media/access/{user_id}/{operation}', confirm: true),
        ],
      ),
      PanelSection(
        (l) => l.app_ownerPanelUsers,
        path: '/owner/identity-media/users',
        keyPath: ['users'],
        titleKeys: ['email', 'name', 'id'],
        commands: [
          PanelCommand(
            'grant',
            (l) => l.app_ownerPanelSetAccess,
            method: 'PUT',
            path: '/owner/identity-media/access',
            fields: (l, row) => [
              OwnerField('operation', l.app_ownerPanelOperation,
                  kind: OwnerFieldKind.choice, initial: _identityOperations.first, options: _same(_identityOperations)),
              OwnerField('allowed', l.app_ownerPanelAllowed, kind: OwnerFieldKind.toggle, initial: 'true'),
              OwnerField('identity_bases', l.app_ownerPanelIdentityBases,
                  kind: OwnerFieldKind.multi,
                  initial: 'self',
                  options: _same(const ['self', 'consented_person', 'licensed_public_figure'])),
              OwnerField('subject_scope', l.app_ownerPanelSubjectScope,
                  kind: OwnerFieldKind.choice, initial: 'any', options: _same(const ['any', 'exact'])),
              OwnerField('subject_reference', l.app_ownerPanelSubjectReference, optional: true),
              OwnerField('note', l.app_ownerReason, optional: true),
            ],
            body: (v, row, snapshot) => {'user_id': row['id'], ...v},
          ),
        ],
      ),
      PanelSection((l) => l.app_ownerPanelRecoveryReview, path: '/owner/identity-media/executions/recovery-review?limit=50'),
      PanelSection((l) => l.app_ownerPanelPolicy, keyPath: ['policy']),
    ],
  ),

  // Creative studio capabilities and their per-capability policy.
  OwnerPanel(
    'studio-governance',
    Icons.palette_outlined,
    (l) => l.app_ownerDomainStudioGovernance,
    path: '/owner/studio-governance',
    sections: [
      PanelSection(
        (l) => l.app_ownerPanelCapabilities,
        keyPath: ['capabilities'],
        titleKeys: ['title', 'capability_id'],
        commands: [
          PanelCommand.policy(
            'policy',
            (l) => l.app_ownerPanelEditPolicy,
            method: 'PATCH',
            path: '/owner/studio-governance/{capability_id}',
            policy: (row, snapshot) => row.child('policy'),
            // The backend takes the whole policy (without its version).
            body: (changed, row, snapshot) => {...row.child('policy'), ...changed}..remove('version'),
          ),
        ],
      ),
    ],
  ),

  // Security Lab: policy, grants, targets, findings, learned rules, release gates and scans.
  OwnerPanel(
    'security-lab',
    Icons.security_outlined,
    (l) => l.app_ownerDomainSecurityLab,
    path: '/owner/security-lab',
    commands: [
      PanelCommand.policy('policy', (l) => l.app_ownerPanelEditPolicy,
          method: 'PATCH', path: '/owner/security-lab/policy', policy: (row, snapshot) => snapshot.child('policy')),
    ],
    sections: [
      PanelSection(
        (l) => l.app_ownerPanelGrants,
        keyPath: ['grants'],
        titleKeys: ['user_id', 'id'],
        commands: [
          PanelCommand('revoke', (l) => l.app_ownerActionRevoke,
              method: 'POST',
              path: '/owner/security-lab/grants/{user_id}/revoke',
              confirm: true,
              when: (row) => row['revoked_at'] == null),
        ],
      ),
      PanelSection(
        (l) => l.app_ownerPanelTargets,
        keyPath: ['targets'],
        titleKeys: ['origin', 'id'],
        commands: [
          PanelCommand(
            'clone',
            (l) => l.app_ownerPanelCloneTarget,
            method: 'POST',
            path: '/owner/security-lab/clone-targets',
            fields: (l, row) => [OwnerField('origin', l.app_ownerPanelOrigin, pattern: RegExp(r'^https?://'))],
            body: (v, row, snapshot) => {'source_target_id': row['id'], 'origin': v['origin']},
          ),
        ],
      ),
      PanelSection(
        (l) => l.app_ownerPanelUsers,
        path: '/owner/security-lab/eligible-users',
        list: true,
        titleKeys: ['email', 'name', 'id'],
        commands: [
          PanelCommand(
            'grant',
            (l) => l.app_ownerPanelGrant,
            method: 'POST',
            path: '/owner/security-lab/grants',
            fields: (l, row) => [
              OwnerField('level', l.app_ownerPanelLevel,
                  kind: OwnerFieldKind.choice,
                  initial: 'standard',
                  options: _same(const ['standard', 'advanced', 'elite', 'autonomous'])),
              OwnerField('notes', l.app_ownerReason, optional: true),
            ],
            body: (v, row, snapshot) => {'user_id': row['id'], ...v},
          ),
        ],
      ),
      PanelSection(
        (l) => l.app_ownerDomainProjects,
        path: '/owner/security-lab/eligible-projects',
        list: true,
        commands: [
          PanelCommand(
            'register',
            (l) => l.app_ownerPanelRegisterTarget,
            method: 'POST',
            path: '/owner/security-lab/managed-targets',
            fields: (l, row) => [
              OwnerField('origin', l.app_ownerPanelOrigin, pattern: RegExp(r'^https?://')),
              OwnerField('environment', l.app_ownerPanelEnvironment,
                  kind: OwnerFieldKind.choice, initial: 'production', options: _same(const ['production', 'staging'])),
            ],
            body: (v, row, snapshot) => {'project_id': row['id'], ...v},
          ),
        ],
      ),
      PanelSection(
        (l) => l.app_ownerPanelFindings,
        path: '/owner/security-lab/findings',
        list: true,
        titleKeys: ['title', 'rule_id', 'id'],
        commands: [
          PanelCommand(
            'decide',
            (l) => l.app_ownerPanelDecide,
            method: 'POST',
            path: '/owner/security-lab/findings/{id}/decision',
            fields: (l, row) => [
              OwnerField('state', l.app_ownerPanelState,
                  kind: OwnerFieldKind.choice,
                  initial: 'confirmed',
                  options: _same(const ['confirmed', 'false_positive', 'resolved'])),
            ],
          ),
        ],
      ),
      PanelSection(
        (l) => l.app_ownerPanelRules,
        path: '/owner/security-lab/rules',
        list: true,
        commands: [
          PanelCommand('validate', (l) => l.app_ownerActionValidate,
              method: 'POST', path: '/owner/security-lab/rules/{id}/validate'),
          PanelCommand('promote', (l) => l.app_ownerActionPromote,
              method: 'POST', path: '/owner/security-lab/rules/{id}/promote', confirm: true),
        ],
      ),
      PanelSection(
        (l) => l.app_ownerPanelScans,
        path: '/owner/security-lab/scans',
        list: true,
        titleKeys: ['profile', 'target_id', 'id'],
        commands: [
          PanelCommand('gate', (l) => l.app_ownerPanelEvaluateGate,
              method: 'POST',
              path: '/owner/security-lab/release-gates',
              confirm: true,
              body: (v, row, snapshot) => {'scan_id': row['id']}),
        ],
      ),
      PanelSection((l) => l.app_ownerPanelReleaseGates,
          path: '/owner/security-lab/release-gates', list: true, titleKeys: ['decision', 'scan_id', 'id']),
    ],
  ),

  // Project AI: plan and per-user access, provider funding and model evidence.
  OwnerPanel(
    'project-ai',
    Icons.psychology_outlined,
    (l) => l.app_ownerDomainProjectAi,
    path: '/owner/project-ai/access',
    commands: [
      PanelCommand(
        'refresh-models',
        (l) => l.app_ownerPanelRefreshModels,
        method: 'POST',
        path: '/owner/project-ai/models/refresh',
        confirm: true,
        result: (answer) => [
          for (final key in const ['validated', 'unavailable', 'probe_failures', 'revoked'])
            '$key: ${panelScalar(answer[key])}',
        ].join('\n'),
      ),
    ],
    sections: [
      PanelSection(
        (l) => l.app_ownerPanelPlanPolicies,
        keyPath: ['plan_policies'],
        titleKeys: ['_key'],
        commands: [
          PanelCommand.policy('policy', (l) => l.app_ownerPanelEditPolicy,
              method: 'PUT',
              path: '/owner/project-ai/access/plans/{_key}',
              policy: (row, snapshot) => Map<String, Object?>.of(row)..remove('_key')),
        ],
      ),
      PanelSection(
        (l) => l.app_ownerPanelUsers,
        keyPath: ['users'],
        titleKeys: ['email', 'name', 'id'],
        commands: [
          PanelCommand.policy(
            'override',
            (l) => l.app_ownerPanelUserOverride,
            method: 'PUT',
            path: '/owner/project-ai/access/users/{id}',
            policy: (row, snapshot) {
              final existing = snapshot.rows('user_overrides').where((o) => o['user_id'] == row['id']).firstOrNull;
              return existing?.child('policy') ?? snapshot.child('plan_policies').child(row.text('access_class'));
            },
            // The backend takes a whole policy for a user.
            body: (changed, row, snapshot) {
              final existing = snapshot.rows('user_overrides').where((o) => o['user_id'] == row['id']).firstOrNull;
              final base = existing?.child('policy') ?? snapshot.child('plan_policies').child(row.text('access_class'));
              return {...base, ...changed};
            },
          ),
          PanelCommand('clear', (l) => l.app_ownerPanelClear,
              method: 'DELETE',
              path: '/owner/project-ai/access/users/{id}',
              confirm: true,
              when: (row) => row['override_active'] == true),
        ],
      ),
      PanelSection(
        (l) => l.app_ownerPanelProviders,
        keyPath: ['providers'],
        titleKeys: ['id', 'type'],
        commands: [
          PanelCommand(
            'finance',
            (l) => l.app_ownerPanelFunding,
            method: 'PUT',
            path: '/owner/project-ai/providers/{id}/finance',
            prefetch: '/owner/project-ai/providers/{id}/finance',
            fields: (l, row) => [
              OwnerField('funded_credit_usd', l.app_ownerPanelFundedUsd,
                  kind: OwnerFieldKind.decimal, initial: panelScalar(row['funded_usd'] ?? 0)),
              OwnerField('low_balance_threshold_usd', l.app_ownerPanelLowUsd,
                  kind: OwnerFieldKind.decimal, initial: panelScalar(row['low_balance_threshold_usd'] ?? 0)),
              OwnerField('critical_balance_threshold_usd', l.app_ownerPanelCriticalUsd,
                  kind: OwnerFieldKind.decimal, initial: panelScalar(row['critical_balance_threshold_usd'] ?? 0)),
              OwnerField('enabled', l.app_ownerBillingEnable, kind: OwnerFieldKind.toggle, initial: '${row['enabled'] == true}'),
              OwnerField('balance_amount_private', l.app_ownerPanelPrivateBalance,
                  kind: OwnerFieldKind.toggle, initial: '${row['balance_amount_private'] == true}'),
            ],
          ),
          PanelCommand('attest', (l) => l.app_ownerPanelAttestFunding,
              method: 'POST',
              path: '/owner/project-ai/providers/{id}/funding-attestation',
              confirm: true,
              body: (v, row, snapshot) => {'funded_confirmed': true}),
        ],
      ),
    ],
  ),

  // Conversation limits by scope (global defaults, plan, user) and live conversation control.
  OwnerPanel(
    'conversation-governance',
    Icons.forum_outlined,
    (l) => l.app_ownerDomainConversationGovernance,
    path: '/owner/conversation-governance',
    commands: [
      PanelCommand.policy(
        'global',
        (l) => l.app_ownerPanelGlobalLimits,
        method: 'PUT',
        path: '/owner/conversation-governance/policies/global/default',
        policy: (row, snapshot) => _limits(snapshot, 'global', 'default'),
        body: (changed, row, snapshot) =>
            {'expected_version': _policyVersion(snapshot, 'global', 'default'), 'values': changed},
      ),
    ],
    sections: [
      PanelSection(
        (l) => l.app_ownerPanelPolicies,
        keyPath: ['policies'],
        titleKeys: ['scope', 'identifier'],
        commands: [
          PanelCommand.policy(
            'edit',
            (l) => l.app_ownerPanelEditPolicy,
            method: 'PUT',
            path: '/owner/conversation-governance/policies/{scope}/{identifier}',
            policy: (row, snapshot) => _limits(snapshot, row.text('scope'), row.text('identifier')),
            body: (changed, row, snapshot) => {'expected_version': row['version'], 'values': changed},
          ),
          PanelCommand('reset', (l) => l.app_ownerPortalReset,
              method: 'POST',
              path: '/owner/conversation-governance/policies/{scope}/{identifier}/reset',
              confirm: true,
              body: (v, row, snapshot) => {'expected_version': row['version']}),
        ],
      ),
      PanelSection(
        (l) => l.app_ownerPanelUsers,
        keyPath: ['users'],
        titleKeys: ['email', 'name', 'id'],
        commands: [
          PanelCommand.policy(
            'limits',
            (l) => l.app_ownerPanelUserLimits,
            method: 'PUT',
            path: '/owner/conversation-governance/policies/user/{id}',
            policy: (row, snapshot) => _limits(snapshot, 'user', row.text('id'), plan: row.text('plan')),
            body: (changed, row, snapshot) =>
                {'expected_version': _policyVersion(snapshot, 'user', row.text('id')), 'values': changed},
          ),
        ],
      ),
      PanelSection(
        (l) => l.app_ownerPanelConversations,
        path: '/owner/conversation-governance/conversations',
        list: true,
        commands: [
          for (final action in ['pause', 'resume', 'close'])
            PanelCommand(
              action,
              (l) => switch (action) {
                'pause' => l.app_ownerActionPause,
                'resume' => l.app_ownerActionResume,
                _ => l.app_ownerPanelClose,
              },
              method: 'POST',
              path: '/owner/conversation-governance/conversations/{id}',
              fields: _reason,
              body: (v, row, snapshot) => {'action': action, 'user_id': row['user_id'], 'note': v['note'] ?? ''},
            ),
        ],
      ),
      PanelSection((l) => l.app_ownerPanelAssistants, keyPath: ['assistants']),
      PanelSection((l) => l.app_ownerPanelDefaults, keyPath: ['defaults']),
    ],
  ),

  // Mobile release records and store readiness (read-only, as on the web).
  OwnerPanel(
    'mobile-delivery',
    Icons.phone_iphone_outlined,
    (l) => l.app_ownerDomainMobileDelivery,
    path: '/owner/mobile/readiness',
    sections: [
      PanelSection((l) => l.app_ownerPanelPlatforms, keyPath: ['platforms']),
      PanelSection((l) => l.app_ownerPanelReleases,
          path: '/owner/mobile/releases', list: true, titleKeys: ['version', 'platform', 'id']),
    ],
  ),
  ...ownerOpsPanels,
  ...ownerWorkspacePanels,
];

/// The effective limits for a scope: defaults, then the plan's, then the scope's own values.
PanelRow _limits(PanelRow snapshot, String scope, String identifier, {String plan = ''}) {
  PanelRow values(String s, String id) =>
      snapshot.rows('policies').where((p) => p['scope'] == s && p['identifier'] == id).firstOrNull?.child('values') ?? const {};
  return {
    ...snapshot.child('defaults'),
    if (scope != 'global') ...values('global', 'default'),
    if (scope == 'user' && plan.isNotEmpty) ...values('plan', plan),
    ...values(scope, identifier),
  };
}

int _policyVersion(PanelRow snapshot, String scope, String identifier) =>
    snapshot.rows('policies').where((p) => p['scope'] == scope && p['identifier'] == identifier).firstOrNull?.integer('version') ??
    0;

OwnerPanel? ownerPanelById(String id) => ownerPanels.where((p) => p.id == id).firstOrNull;
