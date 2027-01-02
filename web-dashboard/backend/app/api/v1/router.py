"""API router configuration."""

from fastapi import APIRouter, Depends

from app.api.owner import (
    ads_management as owner_ads_management,
    conversation_governance as owner_conversation_governance,
    external_activation as owner_external_activation,
    growth_access as owner_growth_access,
    identity_media as owner_identity_media,
    growth_pilots as owner_growth_pilots,
    growth_paid_campaigns as owner_growth_paid_campaigns,
    project_ai as owner_project_ai,
    control_plane,
    final_platform_integration,
    free_tier,
    three_d,
    operations_integration,
    platform_integration,
    production_runtime,
    security_integration,
    security_lab as owner_security_lab,
    studio_governance as owner_studio_governance,
)
from app.api.owner import portal as owner_portal
from app.api.v1.endpoints import (
    academy,
    ads,
    ai_agents,
    ai_providers,
    auth,
    audio_song_artifacts,
    backups,
    billing,
    capabilities,
    communications,
    containers,
    dashboard,
    databases,
    final_integration,
    firebase_phone,
    governance,
    growth_access,
    growth_advanced_integrations,
    growth_analytics,
    growth_campaigns,
    growth_content,
    growth_leads,
    growth_inbox,
    growth_paid_campaigns,
    growth_provider_connectors,
    growth_social_accounts,
    identity,
    identity_media,
    incidents,
    integration,
    knowledge,
    locale,
    live_media,
    meetings,
    mobile_delivery,
    mobile_store_billing,
    monitoring,
    notifications,
    organizations,
    permissions,
    portal,
    professional,
    project_executions,
    project_previews,
    project_conversations,
    realtime_media,
    projects,
    reports,
    roles,
    search,
    security,
    security_lab,
    servers,
    settings,
    social,
    social_inbox,
    social_meta_callbacks,
    social_publishing,
    studio,
    support,
    tasks,
    teams,
    three_d_jobs,
    user_telegram,
    users,
    websocket,
    workflows,
    workforce,
    workspaces,
)
from app.core.auth import require_super_owner
from app.services.free_tier import (
    enforce_free_project_request,
    enforce_free_workspace_request,
    require_non_free_user,
)

api_router = APIRouter()
restricted = [Depends(require_non_free_user)]

api_router.include_router(locale.router, prefix="/locale", tags=["Locale"])
api_router.include_router(
    audio_song_artifacts.router,
    prefix="/audio-song-artifacts",
    tags=["Open Song Artifact Ingress"],
)
api_router.include_router(portal.router, prefix="/portal", tags=["Public Portal"])
api_router.include_router(
    capabilities.router, prefix="/capabilities", tags=["Capabilities"]
)
api_router.include_router(studio.router, prefix="/studio", tags=["Production Studio"])
api_router.include_router(live_media.router, prefix="/studio/live-media", tags=["Live Media Studio"])
api_router.include_router(identity_media.router)
api_router.include_router(project_previews.router)
api_router.include_router(
    mobile_delivery.router, prefix="/mobile", tags=["Mobile Delivery"]
)
api_router.include_router(
    mobile_store_billing.router, prefix="/billing/mobile-store", tags=["Mobile Store Billing"]
)
api_router.include_router(auth.router, prefix="/auth", tags=["Authentication"])
api_router.include_router(
    firebase_phone.router, prefix="/auth/phone", tags=["Authentication"]
)
api_router.include_router(identity.router, prefix="/auth", tags=["Authentication"])
api_router.include_router(
    users.router, prefix="/users", tags=["Users"], dependencies=restricted
)
api_router.include_router(
    organizations.router,
    prefix="/organizations",
    tags=["Organizations"],
    dependencies=restricted,
)
api_router.include_router(
    workspaces.router,
    prefix="/workspaces",
    tags=["Workspaces"],
    dependencies=[Depends(enforce_free_workspace_request)],
)
api_router.include_router(
    project_executions.router,
    prefix="/projects",
    tags=["Project Executions"],
    dependencies=[Depends(enforce_free_project_request)],
)
api_router.include_router(
    projects.router,
    prefix="/projects",
    tags=["Projects"],
    dependencies=[Depends(enforce_free_project_request)],
)
api_router.include_router(
    three_d_jobs.router,
    prefix="/projects",
    tags=["3D Generation"],
)
api_router.include_router(
    ai_agents.router, prefix="/ai/agents", tags=["AI Agents"], dependencies=restricted
)
api_router.include_router(
    ai_providers.router,
    prefix="/ai/providers",
    tags=["AI Providers"],
    dependencies=restricted,
)
api_router.include_router(
    workflows.router, prefix="/workflows", tags=["Workflows"], dependencies=restricted
)
api_router.include_router(
    servers.router,
    prefix="/infrastructure/servers",
    tags=["Servers"],
    dependencies=restricted,
)
api_router.include_router(
    containers.router,
    prefix="/infrastructure/containers",
    tags=["Containers"],
    dependencies=restricted,
)
api_router.include_router(
    databases.router,
    prefix="/infrastructure/databases",
    tags=["Databases"],
    dependencies=restricted,
)
api_router.include_router(
    monitoring.router,
    prefix="/monitoring",
    tags=["Monitoring"],
    dependencies=restricted,
)
api_router.include_router(
    security.router, prefix="/security", tags=["Security"], dependencies=restricted
)
api_router.include_router(
    security_lab.router, prefix="/security-lab", tags=["Security Lab"], dependencies=restricted
)
api_router.include_router(
    tasks.router, prefix="/tasks", tags=["Tasks"], dependencies=restricted
)
api_router.include_router(
    teams.router, prefix="/teams", tags=["Teams"], dependencies=restricted
)
api_router.include_router(
    meetings.router, prefix="/meetings", tags=["Meetings"], dependencies=restricted
)
api_router.include_router(
    knowledge.router, prefix="/knowledge", tags=["Knowledge"], dependencies=restricted
)
api_router.include_router(
    workforce.router, prefix="/workforce", tags=["Workforce"], dependencies=restricted
)
api_router.include_router(
    academy.router, prefix="/academy", tags=["Academy"], dependencies=restricted
)
api_router.include_router(
    professional.router, prefix="/professional", tags=["Professional Evidence"], dependencies=restricted
)
api_router.include_router(
    dashboard.router, prefix="/dashboard", tags=["Dashboard"], dependencies=restricted
)
api_router.include_router(
    search.router, prefix="/search", tags=["Search"], dependencies=restricted
)
api_router.include_router(
    notifications.router,
    prefix="/notifications",
    tags=["Notifications"],
)
api_router.include_router(
    communications.router,
    prefix="/communications",
    tags=["Communications"],
)
api_router.include_router(growth_access.router, prefix="/growth-social", tags=["Growth & Social"])
api_router.include_router(growth_advanced_integrations.router, prefix="/growth-social", tags=["Growth Advanced Integrations"])
api_router.include_router(growth_analytics.router, prefix="/growth-social/analytics", tags=["Growth Analytics"])
api_router.include_router(growth_campaigns.router, prefix="/growth-social/campaigns", tags=["Growth Campaigns"])
api_router.include_router(growth_content.router, prefix="/growth-social/content", tags=["Growth Content"])
api_router.include_router(growth_leads.router, prefix="/growth-social/leads", tags=["Growth Leads"])
api_router.include_router(growth_inbox.router, prefix="/growth-social/inbox", tags=["Growth Inbox"])
api_router.include_router(growth_paid_campaigns.router, prefix="/growth-social/paid-campaigns", tags=["Growth Paid Campaigns"])
api_router.include_router(growth_provider_connectors.router, prefix="/growth-social", tags=["Growth Provider Connectors"])
api_router.include_router(growth_social_accounts.router, prefix="/growth-social", tags=["Growth Social Accounts"])
api_router.include_router(social.router, prefix="/social", tags=["Social Connectors"])
api_router.include_router(social_publishing.router, prefix="/social", tags=["Social Publishing"])
api_router.include_router(ads.router, prefix="/ads", tags=["Meta Ads"])
api_router.include_router(social_inbox.router, prefix="/social", tags=["Social Inbox"])
api_router.include_router(social_meta_callbacks.router, prefix="/social", tags=["Social Meta Callbacks"])
api_router.include_router(
    user_telegram.router,
    prefix="/telegram",
    tags=["User Telegram"],
)
api_router.include_router(
    incidents.router,
    prefix="/incidents",
    tags=["Incidents"],
    dependencies=restricted,
)
api_router.include_router(
    governance.router,
    prefix="/governance",
    tags=["Governance and Approvals"],
    dependencies=restricted,
)
api_router.include_router(settings.router, prefix="/settings", tags=["Settings"])
api_router.include_router(support.router, prefix="/support", tags=["Support"])
api_router.include_router(
    roles.router, prefix="/roles", tags=["Roles"], dependencies=restricted
)
api_router.include_router(
    permissions.router,
    prefix="/permissions",
    tags=["Permissions"],
    dependencies=restricted,
)
api_router.include_router(
    reports.router, prefix="/reports", tags=["Reports"], dependencies=restricted
)
api_router.include_router(
    billing.router, prefix="/billing", tags=["Billing and Payments"]
)
api_router.include_router(
    backups.router,
    prefix="/backups",
    tags=["Backup and Recovery"],
    dependencies=restricted,
)
api_router.include_router(project_conversations.router, prefix="/project-conversations", tags=["Project Conversations"])
api_router.include_router(websocket.router, prefix="/realtime", tags=["Realtime"])
api_router.include_router(realtime_media.router, prefix="/realtime", tags=["Realtime Media"])
api_router.include_router(
    integration.router,
    prefix="/integration",
    tags=["AIOS Integration"],
    dependencies=restricted,
)
api_router.include_router(
    final_integration.router,
    prefix="/final-integration",
    tags=["Final Integration"],
    dependencies=restricted,
)

owner_router = APIRouter(dependencies=[Depends(require_super_owner)])
owner_router.include_router(platform_integration.router)
owner_router.include_router(operations_integration.router)
owner_router.include_router(security_integration.router)
owner_router.include_router(owner_security_lab.router)
owner_router.include_router(production_runtime.router)
owner_router.include_router(final_platform_integration.router)
owner_router.include_router(free_tier.router)
owner_router.include_router(owner_conversation_governance.router)
owner_router.include_router(three_d.router)
owner_router.include_router(owner_portal.router)
owner_router.include_router(mobile_delivery.router, prefix="/owner/mobile", tags=["Owner Mobile Delivery"])
owner_router.include_router(control_plane.router)
owner_router.include_router(owner_growth_access.router)
owner_router.include_router(owner_growth_pilots.router)
owner_router.include_router(owner_growth_paid_campaigns.router)
owner_router.include_router(owner_ads_management.router)
owner_router.include_router(owner_project_ai.router)
owner_router.include_router(owner_external_activation.router)
owner_router.include_router(owner_studio_governance.router)
owner_router.include_router(owner_identity_media.router)
api_router.include_router(owner_router)
