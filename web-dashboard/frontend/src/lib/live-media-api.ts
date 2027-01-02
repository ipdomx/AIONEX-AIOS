import { apiClient } from "@/lib/api-client";

export type LiveMediaKind =
  | "image"
  | "video"
  | "speech"
  | "transcript"
  | "dubbing"
  | "music"
  | "song";

export type LiveMediaCapabilityState = {
  ready: boolean;
  worker_live: boolean;
  requires_provider_preflight?: boolean;
  secondary_account_used?: boolean;
};

export type LiveMediaCapabilities = {
  schema: string;
  image: LiveMediaCapabilityState;
  video: LiveMediaCapabilityState;
  speech: LiveMediaCapabilityState;
  transcript: LiveMediaCapabilityState;
  dubbing: LiveMediaCapabilityState;
  music: LiveMediaCapabilityState;
  open_song: LiveMediaCapabilityState;
  credentials_returned: false;
};

export type LiveMediaJob = {
  kind: LiveMediaKind;
  id: string;
  graph_id?: string | null;
  scene_key?: string;
  status: string;
  provider?: string | null;
  model?: string | null;
  attempts: number;
  max_attempts: number;
  actual_cost_usd?: number | null;
  created_at: string;
  error_code?: string | null;
};

export type LiveMediaJobList = {
  jobs: LiveMediaJob[];
  credential_returned: false;
  raw_provider_job_id_returned: false;
};

export type LiveMediaResult = Record<string, unknown> & {
  kind: LiveMediaKind;
  status?: string;
  execution_id?: string;
  id?: string;
  graph_id?: string;
};

export async function getLiveMediaCapabilities(): Promise<LiveMediaCapabilities> {
  return apiClient.get<LiveMediaCapabilities>("/studio/live-media/capabilities");
}

export async function listLiveMediaJobs(): Promise<LiveMediaJobList> {
  return apiClient.get<LiveMediaJobList>("/studio/live-media/jobs");
}

export async function createLiveMedia(
  kind: LiveMediaKind,
  payload: Record<string, unknown>,
): Promise<LiveMediaResult> {
  return apiClient.post<LiveMediaResult>(`/studio/live-media/${kind}`, payload);
}

export async function getLiveMediaStatus(
  kind: LiveMediaKind,
  id: string,
): Promise<Record<string, unknown>> {
  const encoded = encodeURIComponent(id);
  return apiClient.get<Record<string, unknown>>(
    `/studio/live-media/${kind}/${encoded}`,
  );
}

export type DubbingFailedSegment = {
  segment_id: string;
  speaker_key: string | null;
  voice: string | null;
  error_code: string | null;
  start_ms: number;
  end_ms: number;
  target_duration_ms: number;
  fit_window_ms: number;
  provider_audio_duration_seconds: number | null;
  replacement_generation: number;
  replacements_remaining: number;
  replacement_max_cost_usd: number;
  translated_text: string;
  last_text_source: "translation" | "user";
};

export type DubbingFailedSegments = {
  kind: "dubbing";
  execution_id: string;
  status: string;
  replaceable: boolean;
  speed_range: [number, number];
  max_text_chars: number;
  segments: DubbingFailedSegment[];
  credential_returned: false;
};

export async function getDubbingFailedSegments(
  executionId: string,
): Promise<DubbingFailedSegments> {
  const encoded = encodeURIComponent(executionId);
  return apiClient.get<DubbingFailedSegments>(
    `/studio/live-media/dubbing/${encoded}/failed-segments`,
  );
}

export async function replaceDubbingSegment(
  executionId: string,
  segmentId: string,
  payload: {
    replacement_text: string | null;
    speed: number;
    synthetic_voice_disclosure_accepted: true;
    approved_additional_cost_usd: number;
  },
): Promise<LiveMediaResult> {
  const execution = encodeURIComponent(executionId);
  const segment = encodeURIComponent(segmentId);
  return apiClient.post<LiveMediaResult>(
    `/studio/live-media/dubbing/${execution}/segments/${segment}/replace`,
    payload,
  );
}
