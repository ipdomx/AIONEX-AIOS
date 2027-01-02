"use client";

import { useCallback, useEffect, useState } from "react";
import { Loader2, RotateCcw, X } from "lucide-react";

import {
  getDubbingFailedSegments,
  replaceDubbingSegment,
  type DubbingFailedSegment,
  type DubbingFailedSegments,
} from "@/lib/live-media-api";

const inputClass =
  "glass-input w-full rounded-xl px-4 py-3 text-sm text-white outline-hidden disabled:cursor-not-allowed disabled:opacity-50";

const SPEEDS = [1, 1.05, 1.1, 1.15, 1.2, 1.25];

function seconds(ms: number) {
  return `${(ms / 1000).toFixed(2)} s`;
}

function reason(segment: DubbingFailedSegment) {
  if (
    segment.error_code === "provider_audio_duration" ||
    segment.error_code === "segment_exceeds_timing_window"
  ) {
    const spoken = segment.provider_audio_duration_seconds;
    return spoken
      ? `The spoken line took ${spoken.toFixed(2)} s, longer than the ${seconds(segment.fit_window_ms)} it may use. Shorten the line or speed it up slightly.`
      : `The spoken line was longer than the ${seconds(segment.fit_window_ms)} it may use. Shorten the line or speed it up slightly.`;
  }
  return `The voice provider failed this segment (${segment.error_code ?? "unknown"}).`;
}

function SegmentEditor({
  executionId,
  segment,
  maxChars,
  onReplaced,
}: {
  executionId: string;
  segment: DubbingFailedSegment;
  maxChars: number;
  onReplaced: (message: string) => void;
}) {
  const [text, setText] = useState(segment.translated_text);
  const [speed, setSpeed] = useState(1);
  const [disclosure, setDisclosure] = useState(false);
  const [costApproved, setCostApproved] = useState(false);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");

  const trimmed = text.trim();
  const changed = trimmed !== segment.translated_text.trim();
  const exhausted = segment.replacements_remaining <= 0;
  const disabled =
    busy ||
    exhausted ||
    !disclosure ||
    !costApproved ||
    !trimmed ||
    trimmed.length > maxChars;

  async function regenerate() {
    setBusy(true);
    setError("");
    try {
      await replaceDubbingSegment(executionId, segment.segment_id, {
        replacement_text: changed ? trimmed : null,
        speed,
        synthetic_voice_disclosure_accepted: true,
        approved_additional_cost_usd: segment.replacement_max_cost_usd,
      });
      onReplaced(
        `Segment ${segment.segment_id} queued again (attempt ${segment.replacement_generation + 2}).`,
      );
    } catch (err) {
      setError(
        err instanceof Error ? err.message : "Segment regeneration failed.",
      );
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="space-y-3 rounded-xl border border-white/10 bg-white/2.5 p-4">
      <div className="flex flex-wrap items-center justify-between gap-2 text-xs">
        <span className="font-semibold text-white">
          {segment.segment_id} · {segment.speaker_key ?? "speaker"} ·{" "}
          {segment.voice ?? "voice"}
        </span>
        <span className="text-white/40">
          {seconds(segment.start_ms)} → {seconds(segment.end_ms)} · window{" "}
          {seconds(segment.target_duration_ms)} (up to{" "}
          {seconds(segment.fit_window_ms)})
        </span>
      </div>
      <p className="text-xs leading-5 text-rose-200/80">{reason(segment)}</p>
      <label className="block space-y-2 text-xs font-medium text-white/60">
        Line to speak ({trimmed.length}/{maxChars})
        <textarea
          className={`${inputClass} min-h-20`}
          value={text}
          maxLength={maxChars}
          disabled={busy || exhausted}
          onChange={(e) => setText(e.target.value)}
        />
      </label>
      <div className="grid gap-3 md:grid-cols-2">
        <label className="space-y-2 text-xs font-medium text-white/60">
          Voice pace
          <select
            className={inputClass}
            value={speed}
            disabled={busy || exhausted}
            onChange={(e) => setSpeed(Number(e.target.value))}
          >
            {SPEEDS.map((value) => (
              <option key={value} value={value}>
                {value === 1 ? "Normal (1.00×)" : `${value.toFixed(2)}×`}
              </option>
            ))}
          </select>
        </label>
        <div className="space-y-1 text-[11px] leading-5 text-white/40">
          <div>
            Attempts left for this segment: {segment.replacements_remaining}
          </div>
          <div>
            Extra cost, at most ${segment.replacement_max_cost_usd.toFixed(4)}
          </div>
          <div>
            {changed
              ? "Your shorter line will be spoken."
              : "The original translation will be spoken again."}
          </div>
        </div>
      </div>
      <label className="flex items-start gap-3 text-xs text-white/70">
        <input
          type="checkbox"
          className="mt-0.5"
          checked={disclosure}
          disabled={busy || exhausted}
          onChange={(e) => setDisclosure(e.target.checked)}
        />
        The result is an AI-generated synthetic stock voice and will not be
        presented as a real person&apos;s voice.
      </label>
      <label className="flex items-start gap-3 text-xs text-white/70">
        <input
          type="checkbox"
          className="mt-0.5"
          checked={costApproved}
          disabled={busy || exhausted}
          onChange={(e) => setCostApproved(e.target.checked)}
        />
        I approve an additional charge of up to $
        {segment.replacement_max_cost_usd.toFixed(4)} for this new attempt.
      </label>
      {error && <p className="text-xs text-rose-300">{error}</p>}
      <button
        type="button"
        className="btn-primary disabled:cursor-not-allowed disabled:opacity-40"
        disabled={disabled}
        onClick={() => void regenerate()}
      >
        {busy ? (
          <Loader2 className="h-4 w-4 animate-spin" />
        ) : (
          <RotateCcw className="h-4 w-4" />
        )}
        {exhausted ? "No attempts left" : "Regenerate this segment"}
      </button>
    </div>
  );
}

export function DubbingSegmentRepair({
  executionId,
  onClose,
  onChanged,
}: {
  executionId: string;
  onClose: () => void;
  onChanged: (message: string) => void;
}) {
  const [data, setData] = useState<DubbingFailedSegments | null>(null);
  const [error, setError] = useState("");

  const load = useCallback(async () => {
    try {
      setError("");
      setData(await getDubbingFailedSegments(executionId));
    } catch (err) {
      setError(
        err instanceof Error ? err.message : "Failed segments are unavailable.",
      );
    }
  }, [executionId]);

  useEffect(() => {
    void load();
  }, [load]);

  return (
    <div className="glass-card space-y-4 p-5">
      <div className="flex items-start justify-between gap-3">
        <div>
          <h2 className="font-semibold text-white">Fix failed dubbing segments</h2>
          <p className="mt-1 text-xs text-white/40">
            Only the failed segments are regenerated; every finished segment is
            kept. Speech is never cut or stretched after it is generated.
          </p>
        </div>
        <button type="button" className="btn-secondary" onClick={onClose}>
          <X className="h-4 w-4" /> Close
        </button>
      </div>
      {error && <p className="text-xs text-rose-300">{error}</p>}
      {!data && !error && (
        <Loader2 className="h-4 w-4 animate-spin text-crimson-300" />
      )}
      {data && !data.replaceable && (
        <p className="text-xs text-white/50">
          This dubbing is {data.status}; there is no failed segment to fix right
          now.
        </p>
      )}
      {data?.replaceable &&
        data.segments.map((segment) => (
          <SegmentEditor
            key={`${segment.segment_id}-${segment.replacement_generation}`}
            executionId={data.execution_id}
            segment={segment}
            maxChars={data.max_text_chars}
            onReplaced={(message) => {
              onChanged(message);
              void load();
            }}
          />
        ))}
    </div>
  );
}
