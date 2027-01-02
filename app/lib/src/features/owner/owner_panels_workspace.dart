import 'package:flutter/material.dart';

import '../../../l10n/generated/app_localizations.dart';
import 'owner_billing.dart';
import 'owner_form.dart';
import 'owner_panel.dart';

/// OC-5: the rest of the private dashboard (gabarot), outside `/owner/*`:
/// the workspace, AI runtime, identity, infrastructure, monitoring and
/// security pages, and the owner's own account.

Map<String, String> _same(List<String> values) => {for (final v in values) v: v};

List<String> _csv(Object? text) => [for (final s in '${text ?? ''}'.split(',')) if (s.trim().isNotEmpty) s.trim()];

Map<String, String> _projects(PanelRow row) => {
      for (final p in panelRows(row['_options'])) p.text('id'): p.text('name').isEmpty ? p.text('id') : p.text('name'),
    };

/// Transitions offered for a task in its current status (the web's nextActions).
List<String> _taskActions(String status) => switch (status) {
      'todo' => const ['start'],
      'in_progress' => const ['request_review', 'block'],
      'review' => const ['approve', 'rework'],
      'rework' || 'blocked' => const ['start'],
      'done' || 'cancelled' => const ['reopen'],
      _ => const [],
    };

/// Transitions offered for a workforce assignment in its current status.
List<String> _assignmentActions(String status) => switch (status) {
      'assigned' || 'rework' => const ['start'],
      'in_progress' => const ['submit_review'],
      'review' => const ['approve', 'rework'],
      _ => const [],
    };

PanelSection _readOnly(PanelLabel title, String path, {List<String> titleKeys = const ['name', 'title', 'id']}) =>
    PanelSection(title, path: path, titleKeys: titleKeys);

final ownerWorkspacePanels = <OwnerPanel>[
  // The dashboard home (web /).
  OwnerPanel('dashboard', Icons.dashboard_outlined, (l) => l.app_ownerDomainDashboard, path: '/dashboard/stats', sections: [
    PanelSection((l) => l.app_ownerPanelSummary, keyPath: const []),
    _readOnly((l) => l.app_ownerPanelCharts, '/dashboard/charts'),
    _readOnly((l) => l.app_ownerPanelActivity, '/dashboard/activity', titleKeys: const ['title', 'action', 'message', 'id']),
    _readOnly((l) => l.app_ownerPanelIntegrationStatus, '/integration/status'),
    _readOnly((l) => l.app_ownerDomainHealth, '/integration/health'),
  ]),

  // Tasks: create, move through review, comment (web /tasks).
  OwnerPanel(
    'tasks',
    Icons.task_alt_outlined,
    (l) => l.app_ownerDomainTasks,
    path: '/tasks',
    commands: [
      PanelCommand(
        'create',
        (l) => l.app_ownerPanelNewTask,
        method: 'POST',
        path: '/tasks',
        prefetch: '/projects',
        fields: (l, row) => [
          OwnerField('title', l.app_ownerPanelName, minLength: 2),
          OwnerField('description', l.app_ownerBillingDescription, optional: true),
          OwnerField('priority', l.app_ownerPanelPriority,
              kind: OwnerFieldKind.choice, initial: 'medium', options: _same(const ['low', 'medium', 'high', 'critical'])),
          OwnerField('project_id', l.app_ownerDomainProjects,
              kind: OwnerFieldKind.choice, options: {'': '—', ..._projects(row)}),
          OwnerField('tags', l.app_ownerPanelTags, optional: true),
        ],
        body: (v, row, snapshot) {
          final project = panelRows(row['_options']).where((p) => p['id'] == v['project_id']).firstOrNull;
          return {
            'title': v['title'],
            'description': v['description'],
            'priority': v['priority'],
            'project_id': (v['project_id'] ?? '') == '' ? null : v['project_id'],
            'workspace_id': project?['workspace_id'],
            'tags': _csv(v['tags']),
          };
        },
      ),
    ],
    sections: [
      PanelSection((l) => l.app_ownerDomainTasks, keyPath: const ['items'], titleKeys: const ['title', 'id'], commands: [
        for (final action in const ['start', 'request_review', 'block', 'approve', 'rework', 'reopen'])
          PanelCommand(
            action,
            (l) => _workLabel(l, action),
            method: 'POST',
            path: '/tasks/{id}/transition',
            when: (row) => _taskActions(row.text('status')).contains(action),
            fields: (l, row) => [OwnerField('reason', l.app_ownerReason, optional: true, initial: action)],
            body: (v, row, snapshot) => {'action': action, 'reason': v['reason'] ?? action},
          ),
        PanelCommand(
          'comment',
          (l) => l.app_ownerPanelComment,
          method: 'POST',
          path: '/tasks/{id}/comments',
          fields: (l, row) => [OwnerField('body', l.app_ownerPanelComment, minLength: 1)],
          body: (v, row, snapshot) => {'body': v['body'], 'visibility': 'project'},
        ),
      ]),
    ],
  ),

  // Workflows: create, run, see runs (web /workflows).
  OwnerPanel(
    'workflows',
    Icons.account_tree_outlined,
    (l) => l.app_ownerDomainWorkflows,
    path: '/workflows',
    commands: [
      PanelCommand(
        'create',
        (l) => l.app_ownerPanelNewWorkflow,
        method: 'POST',
        path: '/workflows',
        prefetch: '/projects',
        fields: (l, row) => [
          OwnerField('name', l.app_ownerPanelName, minLength: 2),
          OwnerField('description', l.app_ownerBillingDescription, optional: true),
          OwnerField('project_id', l.app_ownerDomainProjects,
              kind: OwnerFieldKind.choice, options: {'': '—', ..._projects(row)}),
          OwnerField('steps', l.app_ownerPanelSteps, minLength: 2),
        ],
        body: (v, row, snapshot) {
          final project = panelRows(row['_options']).where((p) => p['id'] == v['project_id']).firstOrNull;
          return {
            'name': v['name'],
            'description': v['description'],
            'trigger': 'manual',
            'project_id': (v['project_id'] ?? '') == '' ? null : v['project_id'],
            'workspace_id': project?['workspace_id'],
            'steps': [
              for (final (i, step) in _csv(v['steps']).indexed) {'id': 'step-${i + 1}', 'name': step, 'type': 'task'},
            ],
          };
        },
      ),
    ],
    sections: [
      PanelSection((l) => l.app_ownerDomainWorkflows, keyPath: const ['items'], commands: [
        PanelCommand('run', (l) => l.app_ownerPanelRun,
            method: 'POST',
            path: '/workflows/{id}/run',
            confirm: true,
            body: (v, row, snapshot) => {'input': <String, Object?>{}},
            result: (answer) => answer.text('run_status')),
        PanelCommand('runs', (l) => l.app_ownerPanelRuns,
            method: 'GET',
            path: '/workflows/{id}/runs',
            result: (answer) => [
                  for (final run in answer.rows('items')) '${run.text('status')} · ${ownerDate(run.text('created_at'))}',
                ].join('\n')),
      ]),
    ],
  ),

  // Reports: create, regenerate, archive (web /reports).
  OwnerPanel(
    'reports',
    Icons.summarize_outlined,
    (l) => l.app_ownerDomainReports,
    path: '/reports',
    commands: [
      PanelCommand(
        'create',
        (l) => l.app_ownerPanelNewReport,
        method: 'POST',
        path: '/reports',
        fields: (l, row) => [
          OwnerField('name', l.app_ownerPanelName, minLength: 2),
          OwnerField('type', l.app_ownerPanelKind,
              kind: OwnerFieldKind.choice,
              initial: 'operations',
              options: _same(const ['operations', 'financial', 'security', 'project', 'workforce'])),
          OwnerField('summary', l.app_ownerBillingDescription, optional: true),
        ],
        body: (v, row, snapshot) => {...v, 'metrics': <String, Object?>{}, 'format': 'json'},
      ),
    ],
    sections: [
      PanelSection((l) => l.app_ownerDomainReports, keyPath: const ['items'], commands: [
        PanelCommand('regenerate', (l) => l.app_ownerPanelRegenerate,
            method: 'POST', path: '/reports/{id}/regenerate', confirm: true),
        PanelCommand('archive', (l) => l.app_ownerActionArchive,
            method: 'POST', path: '/reports/{id}/archive', confirm: true, when: (row) => row['status'] != 'archived'),
      ]),
    ],
  ),

  // Meetings (web /meetings).
  OwnerPanel('meetings', Icons.groups_outlined, (l) => l.app_ownerDomainMeetings, path: '/meetings?limit=100', sections: [
    PanelSection((l) => l.app_ownerDomainMeetings, keyPath: const ['items'], titleKeys: const ['title', 'id']),
  ]),

  // Digital workforce: members, assignments, incidents (web /workforce).
  OwnerPanel(
    'workforce',
    Icons.engineering_outlined,
    (l) => l.app_ownerDomainWorkforce,
    path: '/workforce/members',
    commands: [
      PanelCommand(
        'member',
        (l) => l.app_ownerPanelNewWorker,
        method: 'POST',
        path: '/workforce/members',
        fields: (l, row) => [
          OwnerField('name', l.app_ownerPanelName, minLength: 2),
          OwnerField('role', l.app_ownerPanelRole, initial: 'Digital Worker'),
          OwnerField('department', l.app_ownerPanelDepartment, initial: 'Delivery'),
          OwnerField('ministry', l.app_ownerPanelMinistry, optional: true),
          OwnerField('skills', l.app_ownerPanelSkills, optional: true),
        ],
        body: (v, row, snapshot) => {...v, 'skills': _csv(v['skills'])},
      ),
      PanelCommand(
        'assignment',
        (l) => l.app_ownerPanelNewAssignment,
        method: 'POST',
        path: '/workforce/assignments',
        prefetch: '/projects',
        fields: (l, row) => [
          OwnerField('title', l.app_ownerPanelName, minLength: 2),
          OwnerField('project_id', l.app_ownerDomainProjects, kind: OwnerFieldKind.choice, options: _projects(row)),
          OwnerField('worker_id', l.app_ownerPanelWorker,
              kind: OwnerFieldKind.choice,
              options: {for (final m in row.rows('items')) m.text('id'): m.text('name')}),
          OwnerField('skills', l.app_ownerPanelSkills, optional: true),
          OwnerField('criteria', l.app_ownerPanelCriteria, optional: true),
        ],
        body: (v, row, snapshot) => {
          'title': v['title'],
          'project_id': v['project_id'],
          'worker_id': v['worker_id'],
          'required_skills': _csv(v['skills']),
          'acceptance_criteria': _csv(v['criteria']),
        },
      ),
      PanelCommand(
        'incident',
        (l) => l.app_ownerPanelNewIncident,
        method: 'POST',
        path: '/workforce/incidents',
        fields: (l, row) => [
          OwnerField('worker_id', l.app_ownerPanelWorker,
              kind: OwnerFieldKind.choice,
              options: {for (final m in row.rows('items')) m.text('id'): m.text('name')}),
          OwnerField('severity', l.app_ownerPanelSeverity,
              kind: OwnerFieldKind.choice, initial: 'medium', options: _same(const ['low', 'medium', 'high', 'critical'])),
          OwnerField('category', l.app_ownerPanelKind, initial: 'quality'),
          OwnerField('description', l.app_ownerBillingDescription, minLength: 2),
        ],
      ),
    ],
    sections: [
      PanelSection((l) => l.app_ownerPanelWorkers, keyPath: const ['items'], commands: [
        for (final action in const ['promote', 'retrain', 'suspend', 'restore'])
          PanelCommand(
            action,
            (l) => _workLabel(l, action),
            method: 'PATCH',
            path: '/workforce/members/{id}/lifecycle',
            confirm: true,
            when: (row) => switch (action) {
              'suspend' => row['status'] != 'suspended' && row['status'] != 'retired',
              'restore' => row['status'] == 'suspended',
              _ => row['status'] != 'retired',
            },
            body: (v, row, snapshot) => {
              'action': action,
              'reason': 'Owner app $action',
              if (action == 'promote') 'grade': (row.integer('grade') + 1).clamp(0, 100),
            },
          ),
        PanelCommand('health', (l) => l.app_ownerPanelEvaluate,
            method: 'POST',
            path: '/workforce/members/{id}/health',
            result: (answer) => [for (final e in answer.entries) if (e.value is! Map && e.value is! List) '${e.key}: ${e.value}'].join('\n')),
      ]),
      PanelSection((l) => l.app_ownerPanelAssignments, path: '/workforce/assignments', titleKeys: const ['title', 'id'], commands: [
        for (final action in const ['start', 'submit_review', 'approve', 'rework'])
          PanelCommand(
            action,
            (l) => _workLabel(l, action),
            method: 'POST',
            path: '/workforce/assignments/{id}/transition',
            confirm: true,
            when: (row) => _assignmentActions(row.text('status')).contains(action),
            body: (v, row, snapshot) => {
              'action': action,
              'reason': 'Owner app $action',
              'evidence': action == 'submit_review' ? {'passed_criteria': row['acceptance_criteria'] ?? const <Object>[]} : const <String, Object?>{},
              'defects': action == 'rework' ? const ['Owner review requested rework'] : const <String>[],
            },
          ),
      ]),
      PanelSection((l) => l.app_ownerDomainIncidents, path: '/workforce/incidents', titleKeys: const ['category', 'description', 'id'], commands: [
        PanelCommand('resolve', (l) => l.app_ownerActionResolve,
            method: 'POST',
            path: '/workforce/incidents/{id}/resolve',
            when: (row) => row['status'] != 'resolved',
            fields: (l, row) => [OwnerField('note', l.app_ownerReason, minLength: 2)],
            body: (v, row, snapshot) => {'note': v['note']}),
      ]),
    ],
  ),

  // The workforce academy: courses, packages, enrollments, certifications (web /academy).
  OwnerPanel(
    'workforce-academy',
    Icons.school_outlined,
    (l) => l.app_ownerDomainWorkforceAcademy,
    path: '/academy/courses',
    commands: [
      PanelCommand(
        'course',
        (l) => l.app_ownerPanelNewCourse,
        method: 'POST',
        path: '/academy/courses',
        fields: (l, row) => [
          OwnerField('code', l.app_ownerBillingCode, minLength: 2),
          OwnerField('title', l.app_ownerPanelName, minLength: 2),
          OwnerField('description', l.app_ownerBillingDescription, optional: true),
          OwnerField('competencies', l.app_ownerPanelSkills, optional: true),
          OwnerField('passing_score', l.app_ownerPanelPassingScore, kind: OwnerFieldKind.integer, initial: '80', max: 100),
        ],
        body: (v, row, snapshot) => {...v, 'competencies': _csv(v['competencies'])},
      ),
    ],
    sections: [
      PanelSection((l) => l.app_ownerPanelCourses, keyPath: const ['items'], titleKeys: const ['title', 'code'], commands: [
        PanelCommand(
          'enroll',
          (l) => l.app_ownerPanelEnroll,
          method: 'POST',
          path: '/academy/courses/{id}/enroll',
          prefetch: '/workforce/members',
          fields: (l, row) => [
            OwnerField('worker_id', l.app_ownerPanelWorker,
                kind: OwnerFieldKind.choice,
                options: {for (final m in panelRows(row['_options'])) m.text('id'): m.text('name')}),
          ],
        ),
        PanelCommand(
          'package',
          (l) => l.app_ownerPanelNewPackage,
          method: 'POST',
          path: '/academy/courses/{id}/packages',
          fields: (l, row) => [
            OwnerField('domain', l.app_ownerPanelDomain, minLength: 2),
            OwnerField('audience', l.app_ownerPanelAudience, minLength: 2),
          ],
          body: (v, row, snapshot) => {
            'idempotency_key': ownerIdempotencyKey(),
            'domain': v['domain'],
            'audience': v['audience'],
            'locales': const ['ar', 'en', 'fr', 'de', 'es', 'tr'],
            'module_count': 2,
            'lessons_per_module': 2,
            'citations': [
              {'citation_id': 'academy-course-source', 'title': row.text('title'), 'uri': 'aionex://academy/courses/${row.text('id')}'},
            ],
          },
        ),
      ]),
      PanelSection((l) => l.app_ownerPanelEnrollments, path: '/academy/enrollments', titleKeys: const ['course_id', 'id'], commands: [
        PanelCommand(
          'assess',
          (l) => l.app_ownerPanelAssess,
          method: 'POST',
          path: '/academy/enrollments/{id}/assess',
          fields: (l, row) => [OwnerField('score', l.app_ownerPanelScore, kind: OwnerFieldKind.integer, min: 0, max: 100)],
          body: (v, row, snapshot) => {'score': v['score'], 'evidence': {'source': 'owner-app'}},
        ),
      ]),
      _readOnly((l) => l.app_ownerPanelCertifications, '/academy/certifications'),
    ],
  ),

  // Knowledge and learning: items, memories, learning events, lessons (web /knowledge).
  OwnerPanel(
    'knowledge',
    Icons.menu_book_outlined,
    (l) => l.app_ownerDomainKnowledge,
    path: '/knowledge/items',
    commands: [
      PanelCommand(
        'item',
        (l) => l.app_ownerPanelNewKnowledge,
        method: 'POST',
        path: '/knowledge/items',
        fields: (l, row) => [
          OwnerField('namespace', l.app_ownerPanelNamespace, initial: 'default'),
          OwnerField('subject', l.app_ownerPanelSubject, minLength: 2),
          OwnerField('content_text', l.app_ownerPanelContent, minLength: 2),
          OwnerField('confidence', l.app_ownerPanelConfidence, kind: OwnerFieldKind.decimal, initial: '0.7'),
          OwnerField('tags', l.app_ownerPanelTags, optional: true),
        ],
        body: (v, row, snapshot) => {
          'scope_type': 'organization',
          ...v,
          'content': {'retained_by': 'owner-app'},
          'tags': _csv(v['tags']),
        },
      ),
      PanelCommand(
        'memory',
        (l) => l.app_ownerPanelNewMemory,
        method: 'PUT',
        path: '/knowledge/memories',
        fields: (l, row) => [
          OwnerField('key', l.app_ownerPanelKey, minLength: 2),
          OwnerField('value', l.app_ownerPanelContent, minLength: 1),
          OwnerField('summary', l.app_ownerBillingDescription, optional: true),
          OwnerField('confidence', l.app_ownerPanelConfidence, kind: OwnerFieldKind.decimal, initial: '0.7'),
        ],
        body: (v, row, snapshot) => {
          'scope_type': 'organization',
          'key': v['key'],
          'value': {'value': v['value']},
          'summary': v['summary'],
          'confidence': v['confidence'],
        },
      ),
      PanelCommand(
        'event',
        (l) => l.app_ownerPanelNewLearningEvent,
        method: 'POST',
        path: '/knowledge/learning-events',
        fields: (l, row) => [
          OwnerField('action', l.app_ownerPanelEvent, minLength: 2),
          OwnerField('outcome', l.app_ownerPanelOutcome,
              kind: OwnerFieldKind.choice, initial: 'success', options: _same(const ['success', 'failure', 'partial'])),
          OwnerField('evidence', l.app_ownerPanelEvidenceReference, optional: true),
          OwnerField('lesson', l.app_ownerPanelLesson, optional: true),
        ],
        body: (v, row, snapshot) => {
          'action': v['action'],
          'context': {'source': 'owner-app'},
          'outcome': v['outcome'],
          'evidence': _csv(v['evidence']),
          'lesson': v['lesson'],
        },
      ),
    ],
    sections: [
      PanelSection((l) => l.app_ownerPanelKnowledgeItems, keyPath: const ['items'], titleKeys: const ['subject', 'id'], commands: [
        for (final accepted in const [true, false])
          PanelCommand(
            accepted ? 'accept' : 'decline',
            (l) => accepted ? l.app_ownerActionApprove : l.app_ownerActionReject,
            method: 'POST',
            path: '/knowledge/items/{id}/verify',
            confirm: true,
            body: (v, row, snapshot) => {'accepted': accepted, 'note': 'Owner app verification'},
          ),
      ]),
      _readOnly((l) => l.app_ownerPanelMemories, '/knowledge/memories', titleKeys: const ['key', 'id']),
      PanelSection((l) => l.app_ownerPanelLearningEvents, path: '/knowledge/learning-events', titleKeys: const ['action', 'id'], commands: [
        for (final accepted in const [true, false])
          PanelCommand(
            accepted ? 'accept' : 'decline',
            (l) => accepted ? l.app_ownerActionApprove : l.app_ownerActionReject,
            method: 'POST',
            path: '/knowledge/learning-events/{id}/verify',
            confirm: true,
            when: (row) => row['status'] != 'verified' && row['status'] != 'rejected',
            body: (v, row, snapshot) => {'accepted': accepted, 'note': 'Owner app verification'},
          ),
        PanelCommand(
          'promote',
          (l) => l.app_ownerActionPromote,
          method: 'POST',
          path: '/knowledge/learning-events/{id}/promote',
          when: (row) => row['status'] == 'verified',
          fields: (l, row) => [
            OwnerField('title', l.app_ownerPanelName, minLength: 2, initial: row.text('action')),
            OwnerField('lesson', l.app_ownerPanelLesson, optional: true, initial: row.text('lesson')),
          ],
          body: (v, row, snapshot) => {...v, 'confidence': 0.8, 'tags': const ['owner-app']},
        ),
      ]),
      _readOnly((l) => l.app_ownerPanelLessons, '/knowledge/lessons'),
    ],
  ),

  // Professional cases (web /professional).
  OwnerPanel(
    'professional',
    Icons.medical_services_outlined,
    (l) => l.app_ownerDomainProfessional,
    path: '/professional/cases',
    commands: [
      PanelCommand(
        'case',
        (l) => l.app_ownerPanelNewCase,
        method: 'POST',
        path: '/professional/cases',
        fields: (l, row) => [
          OwnerField('case_mode', l.app_ownerPanelKind,
              kind: OwnerFieldKind.choice,
              initial: 'clinical_high_stakes',
              options: _same(const ['clinical_high_stakes', 'professional_assistance', 'administrative', 'education'])),
          OwnerField('purpose', l.app_ownerPanelPurpose, minLength: 2),
          OwnerField('subject_reference', l.app_ownerPanelSubjectReference, minLength: 2),
          OwnerField('request_summary', l.app_ownerBillingDescription, minLength: 2),
          OwnerField('direct_identifiers_removed', l.app_ownerPanelIdentifiersRemoved, kind: OwnerFieldKind.toggle, initial: 'true'),
          OwnerField('residency_profile', l.app_ownerPanelResidency, initial: 'tenant-default'),
          for (final i in const [1, 2]) ...[
            OwnerField('source_${i}_title', '${l.app_ownerPanelSource} $i'),
            OwnerField('source_${i}_uri', '${l.app_ownerPanelSource} $i · URL', pattern: RegExp(r'^https?://')),
            OwnerField('source_${i}_sha256', '${l.app_ownerPanelSource} $i · SHA-256', pattern: RegExp(r'^[0-9a-f]{64}$')),
          ],
        ],
        body: (v, row, snapshot) => {
          for (final k in const ['case_mode', 'purpose', 'subject_reference', 'request_summary', 'direct_identifiers_removed', 'residency_profile'])
            k: v[k],
          'citations': [
            for (final i in const [1, 2])
              {'citation_id': 'source-$i', 'title': v['source_${i}_title'], 'uri': v['source_${i}_uri'], 'source_sha256': v['source_${i}_sha256']},
          ],
        },
      ),
    ],
    sections: [
      PanelSection((l) => l.app_ownerPanelCases, keyPath: const ['items'], titleKeys: const ['purpose', 'case_mode', 'id'], commands: [
        for (final decision in const ['approved', 'rejected'])
          PanelCommand(
            decision,
            (l) => decision == 'approved' ? l.app_ownerActionApprove : l.app_ownerActionReject,
            method: 'POST',
            path: '/professional/cases/{id}/review',
            when: (row) => row['status'] != 'closed',
            fields: (l, row) => [OwnerField('rationale', l.app_ownerReason, minLength: 2)],
            body: (v, row, snapshot) => {'decision': decision, 'rationale': v['rationale']},
          ),
        PanelCommand('close', (l) => l.app_ownerPanelClose,
            method: 'POST', path: '/professional/cases/{id}/close', confirm: true, when: (row) => row['status'] != 'closed'),
      ]),
      _readOnly((l) => l.app_ownerPanelProfiles, '/professional/profiles'),
    ],
  ),

  // Identity: users, organizations, teams, roles and permissions (web /users/*).
  OwnerPanel(
    'identity',
    Icons.badge_outlined,
    (l) => l.app_ownerDomainIdentity,
    path: '/users?limit=100',
    commands: [
      PanelCommand(
        'team',
        (l) => l.app_ownerPanelNewTeam,
        method: 'POST',
        path: '/teams',
        fields: (l, row) => [
          OwnerField('name', l.app_ownerPanelName, minLength: 2),
          OwnerField('description', l.app_ownerBillingDescription, optional: true),
        ],
      ),
      PanelCommand(
        'role',
        (l) => l.app_ownerPanelNewRole,
        method: 'POST',
        path: '/roles',
        prefetch: '/permissions/catalogue',
        fields: (l, row) => [
          OwnerField('name', l.app_ownerPanelName, minLength: 2),
          OwnerField('description', l.app_ownerBillingDescription, optional: true),
          OwnerField('permissions', l.app_ownerPanelPermissions,
              kind: OwnerFieldKind.multi,
              options: {for (final p in panelRows(row['_options'])) p.text('id').isEmpty ? p.text('key') : p.text('id'): p.text('name').isEmpty ? p.text('key') : p.text('name')}),
        ],
      ),
    ],
    sections: [
      PanelSection((l) => l.app_ownerPanelUsers, keyPath: const ['items'], titleKeys: const ['email', 'name'], commands: [
        PanelCommand(
          'toggle',
          (l) => l.app_ownerActionToggle,
          method: 'PUT',
          path: '/users/{id}',
          confirm: true,
          body: (v, row, snapshot) => {
            'status': row['status'] == 'active' || row['status'] == 'online' ? 'inactive' : 'active',
          },
        ),
        PanelCommand('delete', (l) => l.app_ownerPanelDelete, method: 'DELETE', path: '/users/{id}', confirm: true),
      ]),
      PanelSection((l) => l.app_ownerPanelTeams, path: '/teams', commands: [
        PanelCommand(
          'member',
          (l) => l.app_ownerPanelAddMember,
          method: 'PUT',
          path: '/teams/{id}/members/{user_id}',
          prefetch: '/users?limit=100',
          fields: (l, row) => [
            OwnerField('user_id', l.app_ownerPanelUsers,
                kind: OwnerFieldKind.choice,
                options: {for (final u in panelRows(row['_options'])) u.text('id'): u.text('email')}),
            OwnerField('membership_role', l.app_ownerPanelRole,
                kind: OwnerFieldKind.choice, initial: 'member', options: _same(const ['member', 'lead'])),
          ],
          body: (v, row, snapshot) => {'membership_role': v['membership_role']},
        ),
        PanelCommand('delete', (l) => l.app_ownerPanelDelete, method: 'DELETE', path: '/teams/{id}', confirm: true),
      ]),
      PanelSection((l) => l.app_ownerPanelRoles, path: '/roles', commands: [
        PanelCommand('delete', (l) => l.app_ownerPanelDelete,
            method: 'DELETE', path: '/roles/{id}', confirm: true, when: (row) => row['is_system'] != true),
      ]),
      _readOnly((l) => l.app_ownerPanelPermissions, '/permissions/catalogue', titleKeys: const ['name', 'key', 'id']),
    ],
  ),

  // AI runtime: agents, providers, supported models (web /ai/*).
  OwnerPanel(
    'ai-runtime',
    Icons.smart_toy_outlined,
    (l) => l.app_ownerDomainAiRuntime,
    path: '/ai/agents',
    commands: [
      PanelCommand(
        'agent',
        (l) => l.app_ownerPanelNewAgent,
        method: 'POST',
        path: '/ai/agents',
        prefetch: '/ai/providers',
        fields: (l, row) => [
          OwnerField('name', l.app_ownerPanelName, minLength: 2),
          OwnerField('role', l.app_ownerPanelRole, minLength: 2),
          OwnerField('department', l.app_ownerPanelDepartment, minLength: 2),
          OwnerField('provider_id', l.app_ownerPanelProviders,
              kind: OwnerFieldKind.choice,
              options: {for (final p in panelRows(row['_options'])) p.text('id'): p.text('name')}),
          OwnerField('model', l.app_ownerPanelModel, minLength: 1),
          OwnerField('system_prompt', l.app_ownerPanelSystemPrompt, optional: true),
        ],
      ),
      PanelCommand(
        'provider',
        (l) => l.app_ownerPanelNewProvider,
        method: 'POST',
        path: '/ai/providers',
        prefetch: '/ai/providers',
        fields: (l, row) => [
          OwnerField('name', l.app_ownerPanelName, minLength: 2),
          OwnerField('type', l.app_ownerPanelKind,
              kind: OwnerFieldKind.choice,
              options: {
                for (final p in panelRows(row['_options']))
                  if (p['runtime_mode'] == 'agent') p.text('type'): p.text('type'),
              }),
          OwnerField('api_key', l.app_ownerPanelApiKey, kind: OwnerFieldKind.secret, optional: true),
          OwnerField('base_url', l.app_ownerPanelOrigin, optional: true, pattern: RegExp(r'^https?://')),
        ],
        body: (v, row, snapshot) => {...v, 'api_key': v['type'] == 'aws_bedrock' ? '' : (v['api_key'] ?? '')},
      ),
    ],
    sections: [
      PanelSection((l) => l.app_ownerPanelAgents, keyPath: const ['items'], commands: [
        PanelCommand(
          'execute',
          (l) => l.app_ownerPanelRun,
          method: 'POST',
          path: '/ai/agents/{id}/execute',
          fields: (l, row) => [OwnerField('prompt', l.app_ownerPanelPrompt, minLength: 2)],
          result: (answer) => '${answer.text('status')} · ${answer.text('id')}',
        ),
        PanelCommand(
          'pause',
          (l) => l.app_ownerActionToggle,
          method: 'PUT',
          path: '/ai/agents/{id}',
          confirm: true,
          body: (v, row, snapshot) => {'status': row['status'] == 'paused' ? 'idle' : 'paused'},
        ),
        PanelCommand('delete', (l) => l.app_ownerPanelDelete, method: 'DELETE', path: '/ai/agents/{id}', confirm: true),
      ]),
      PanelSection((l) => l.app_ownerPanelProviders, path: '/ai/providers', commands: [
        PanelCommand('test', (l) => l.app_ownerActionHealthCheck,
            method: 'POST',
            path: '/ai/providers/{id}/test',
            result: (answer) => '${answer.text('status')} · ${answer.text('latency_ms')} ms · ${answer.text('message')}'),
        PanelCommand('delete', (l) => l.app_ownerPanelDelete, method: 'DELETE', path: '/ai/providers/{id}', confirm: true),
      ]),
      _readOnly((l) => l.app_ownerPanelModels, '/ai/providers/catalog/supported', titleKeys: const ['name', 'type', 'id']),
    ],
  ),

  // Studio jobs and assets across the platform (web /studio and /studio/live-media).
  OwnerPanel('studio-runtime', Icons.movie_creation_outlined, (l) => l.app_ownerDomainStudioRuntime, path: '/studio/jobs?limit=100', sections: [
    PanelSection((l) => l.app_ownerPanelJobs, keyPath: const ['items'], titleKeys: const ['title', 'kind', 'id'], commands: [
      PanelCommand('retry', (l) => l.app_ownerPanelRetry,
          method: 'POST', path: '/studio/jobs/{id}/retry', confirm: true, when: (row) => row['status'] == 'failed'),
      PanelCommand('cancel', (l) => l.app_ownerActionCancel,
          method: 'POST',
          path: '/studio/jobs/{id}/cancel',
          confirm: true,
          when: (row) => const {'queued', 'running', 'pending'}.contains(row['status'])),
    ]),
    PanelSection((l) => l.app_ownerPanelAssets, path: '/studio/assets', titleKeys: const ['title', 'name', 'id'], commands: [
      PanelCommand('archive', (l) => l.app_ownerActionArchive,
          method: 'POST', path: '/studio/assets/{id}/archive', confirm: true, when: (row) => row['status'] != 'archived'),
    ]),
    _readOnly((l) => l.app_ownerPanelLiveMedia, '/studio/live-media/jobs'),
    _readOnly((l) => l.app_ownerPanelCapabilities, '/studio/live-media/capabilities'),
  ]),

  // Infrastructure (web /infrastructure/*).
  OwnerPanel('infrastructure', Icons.storage_outlined, (l) => l.app_ownerDomainInfrastructure, path: '/infrastructure/servers', sections: [
    PanelSection((l) => l.app_ownerPanelServers, keyPath: const ['items']),
    _readOnly((l) => l.app_ownerPanelContainers, '/infrastructure/containers'),
    _readOnly((l) => l.app_ownerPanelDatabases, '/infrastructure/databases'),
  ]),

  // Monitoring (web /monitoring/*).
  OwnerPanel('monitoring', Icons.monitor_heart_outlined, (l) => l.app_ownerDomainMonitoring, path: '/monitoring/alerts', sections: [
    PanelSection((l) => l.app_ownerPanelAlerts, keyPath: const ['items'], titleKeys: const ['title', 'message', 'id']),
    _readOnly((l) => l.app_ownerPanelMetrics, '/monitoring/metrics'),
    _readOnly((l) => l.app_ownerPanelLogs, '/monitoring/logs', titleKeys: const ['message', 'source', 'id']),
  ]),

  // Security (web /security/*).
  OwnerPanel('security', Icons.gpp_maybe_outlined, (l) => l.app_ownerDomainSecurity, path: '/security/threats', sections: [
    PanelSection((l) => l.app_ownerPanelThreats, keyPath: const ['items'], titleKeys: const ['title', 'type', 'id']),
    _readOnly((l) => l.app_ownerPanelEvents, '/security/events', titleKeys: const ['event_type', 'type', 'id']),
    PanelSection((l) => l.app_ownerPanelSessions, path: '/security/sessions', titleKeys: const ['user_email', 'ip_address', 'id'], commands: [
      PanelCommand('revoke', (l) => l.app_ownerActionRevoke, method: 'DELETE', path: '/security/sessions/{id}', confirm: true),
    ]),
    _readOnly((l) => l.app_ownerPanelPolicies, '/security/policies'),
    _readOnly((l) => l.app_ownerDomainAudit, '/security/audit', titleKeys: const ['action', 'event', 'id']),
  ]),

  // The owner's own account: password, MFA, sessions (web /settings and /profile).
  OwnerPanel(
    'my-account',
    Icons.manage_accounts_outlined,
    (l) => l.app_ownerDomainMyAccount,
    path: '/settings',
    commands: [
      PanelCommand(
        'password',
        (l) => l.app_ownerPanelChangePassword,
        method: 'POST',
        path: '/settings/password',
        fields: (l, row) => [
          OwnerField('current_password', l.app_ownerPanelCurrentPassword, kind: OwnerFieldKind.secret),
          OwnerField('new_password', l.app_ownerPanelNewPassword, kind: OwnerFieldKind.secret, minLength: 12),
        ],
      ),
      PanelCommand('mfa-setup', (l) => l.app_ownerPanelMfaSetup,
          method: 'POST',
          path: '/auth/mfa/setup',
          confirm: true,
          result: (answer) => [answer.text('secret'), '', ...[for (final c in (answer['backup_codes'] is List ? answer['backup_codes']! as List<Object?> : const <Object?>[])) '$c']].join('\n')),
      PanelCommand('mfa-verify', (l) => l.app_ownerPanelMfaVerify,
          method: 'POST',
          path: '/auth/mfa/verify',
          fields: (l, row) => [OwnerField('code', l.auth_mfaCode, pattern: RegExp(r'^\d{6}$'))]),
      PanelCommand('sessions', (l) => l.app_ownerPanelEndOtherSessions,
          method: 'DELETE', path: '/settings/sessions', confirm: true, result: (answer) => answer.text('revoked')),
    ],
    sections: [
      PanelSection((l) => l.app_ownerPanelSummary, keyPath: const []),
      _readOnly((l) => l.app_ownerPanelMfa, '/auth/mfa/status'),
      PanelSection((l) => l.app_ownerPanelSessions, path: '/settings/sessions', titleKeys: const ['device', 'user_agent', 'ip_address', 'id'], commands: [
        PanelCommand('revoke', (l) => l.app_ownerActionRevoke,
            method: 'DELETE', path: '/settings/sessions/{id}', confirm: true, when: (row) => row['current'] != true),
      ]),
    ],
  ),
];

String _workLabel(AppLocalizations l, String action) => switch (action) {
      'start' => l.app_ownerPanelStart,
      'request_review' || 'submit_review' => l.app_ownerPanelRequestReview,
      'block' => l.app_ownerPanelBlock,
      'approve' => l.app_ownerActionApprove,
      'rework' => l.app_ownerPanelRework,
      'reopen' => l.app_ownerPanelReopen,
      'promote' => l.app_ownerActionPromote,
      'retrain' => l.app_ownerActionRetrain,
      'suspend' => l.app_ownerActionSuspend,
      'restore' => l.app_ownerActionRestore,
      _ => action,
    };
