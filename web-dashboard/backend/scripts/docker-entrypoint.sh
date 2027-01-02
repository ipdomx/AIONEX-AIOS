#!/bin/sh
set -eu

# Compose bind-mounts operator-managed credentials read-only.  The source file
# may legitimately be root:root mode 0600 on the host, so copy it into a private
# runtime path before dropping privileges.  No credential contents are logged.
if [ "$(id -u)" = "0" ]; then
    source_path="${FIREBASE_ADMIN_CREDENTIALS_JSON:-}"
    if [ -n "$source_path" ] && [ -f "$source_path" ]; then
        runtime_dir=/run/aionex
        runtime_path="$runtime_dir/firebase-admin.json"
        install -d -m 0700 -o aionex -g aionex "$runtime_dir"
        if [ "$source_path" != "$runtime_path" ]; then
            install -m 0400 -o aionex -g aionex "$source_path" "$runtime_path"
        else
            chown aionex:aionex "$runtime_path"
            chmod 0400 "$runtime_path"
        fi
        export FIREBASE_ADMIN_CREDENTIALS_JSON="$runtime_path"
    fi
    r2_secret_source="${AIOS_R2_BACKUP_SECRET_SOURCE:-}"
    if [ -n "$r2_secret_source" ] && [ -f "$r2_secret_source" ]; then
        runtime_dir=/run/aionex
        r2_secret_runtime="$runtime_dir/r2-backup.env"
        install -d -m 0700 -o aionex -g aionex "$runtime_dir"
        install -m 0400 -o aionex -g aionex "$r2_secret_source" "$r2_secret_runtime"
        export BACKUP_OFFSITE_SECRET_FILE="$r2_secret_runtime"
    fi
    backup_encryption_keyring_source="${AIOS_BACKUP_ENCRYPTION_KEYRING_SOURCE:-}"
    if [ -n "$backup_encryption_keyring_source" ] && [ -f "$backup_encryption_keyring_source" ]; then
        runtime_dir=/run/aionex
        backup_encryption_keyring_runtime="$runtime_dir/backup-encryption-keyring.json"
        install -d -m 0700 -o aionex -g aionex "$runtime_dir"
        install -m 0400 -o aionex -g aionex "$backup_encryption_keyring_source" "$backup_encryption_keyring_runtime"
        export BACKUP_OFFSITE_ENCRYPTION_KEYRING_FILE="$backup_encryption_keyring_runtime"
    fi

    project_secret_source="${PROJECT_EXECUTION_SECRET_FILE:-}"
    if [ -n "$project_secret_source" ] && [ -f "$project_secret_source" ]; then
        runtime_dir=/run/aionex
        project_secret_runtime="$runtime_dir/project-openai.env"
        install -d -m 0700 -o aionex -g aionex "$runtime_dir"
        if [ "$project_secret_source" != "$project_secret_runtime" ]; then
            install -m 0400 -o aionex -g aionex "$project_secret_source" "$project_secret_runtime"
        else
            chown aionex:aionex "$project_secret_runtime"
            chmod 0400 "$project_secret_runtime"
        fi
        export PROJECT_EXECUTION_SECRET_FILE="$project_secret_runtime"
    fi

    three_d_secret_source="${THREE_D_RUNPOD_SECRET_FILE:-}"
    if [ -n "$three_d_secret_source" ] && [ -f "$three_d_secret_source" ]; then
        runtime_dir=/run/aionex
        three_d_secret_runtime="$runtime_dir/runpod-gpu.env"
        install -d -m 0700 -o aionex -g aionex "$runtime_dir"
        if [ "$three_d_secret_source" != "$three_d_secret_runtime" ]; then
            install -m 0400 -o aionex -g aionex "$three_d_secret_source" "$three_d_secret_runtime"
        else
            chown aionex:aionex "$three_d_secret_runtime"
            chmod 0400 "$three_d_secret_runtime"
        fi
        export THREE_D_RUNPOD_SECRET_FILE="$three_d_secret_runtime"
    fi

    audio_song_secret_source="${AUDIO_SONG_RUNPOD_SECRET_FILE:-}"
    if [ -n "$audio_song_secret_source" ] && [ -f "$audio_song_secret_source" ]; then
        runtime_dir=/run/aionex
        audio_song_secret_runtime="$runtime_dir/runpod-open-song.env"
        # Keep the directory root-owned while copying. With the worker's minimal
        # capability set, root intentionally has no DAC_OVERRIDE after the
        # directory is handed to aionex.
        install -d -m 0700 -o root -g root "$runtime_dir"
        if [ "$audio_song_secret_source" != "$audio_song_secret_runtime" ]; then
            install -m 0400 -o aionex -g aionex "$audio_song_secret_source" "$audio_song_secret_runtime"
        else
            chown aionex:aionex "$audio_song_secret_runtime"
            chmod 0400 "$audio_song_secret_runtime"
        fi
        chown aionex:aionex "$runtime_dir"
        chmod 0700 "$runtime_dir"
        export AUDIO_SONG_RUNPOD_SECRET_FILE="$audio_song_secret_runtime"
    fi

    if [ "${AUDIO_SONG_ENTRYPOINT_SECRET_BOOTSTRAP_ONLY:-false}" = "true" ]; then
        media_storage_root="${MEDIA_STORAGE_ROOT-/var/lib/aionex/media-assets}"
        if [ -n "$media_storage_root" ]; then
            if [ -e "$media_storage_root" ]; then
                if [ ! -d "$media_storage_root" ] || [ -L "$media_storage_root" ]; then
                    echo "Audio song media storage root is unsafe" >&2
                    exit 1
                fi
                media_storage_meta="$(stat -c '%a:%u:%g' "$media_storage_root")"
                if [ "$media_storage_meta" != "700:1000:1000" ]; then
                    chown aionex:aionex "$media_storage_root"
                    chmod 0700 "$media_storage_root"
                fi
            else
                install -d -m 0700 -o aionex -g aionex "$media_storage_root"
            fi
        fi
        exec su-exec aionex "$@"
    fi

    if [ "${ACADEMY_COURSE_ENTRYPOINT_BOOTSTRAP_ONLY:-false}" = "true" ]; then
        course_package_root="${ACADEMY_COURSE_PACKAGE_ROOT:-/var/lib/aionex/course-packages}"
        if [ -z "$course_package_root" ]; then
            echo "Academy course package root is required" >&2
            exit 1
        fi
        if [ -e "$course_package_root" ]; then
            if [ ! -d "$course_package_root" ] || [ -L "$course_package_root" ]; then
                echo "Academy course package root is unsafe" >&2
                exit 1
            fi
            course_package_meta="$(stat -c '%a:%u:%g' "$course_package_root")"
            if [ "$course_package_meta" != "700:1000:1000" ]; then
                chown aionex:aionex "$course_package_root"
                chmod 0700 "$course_package_root"
            fi
        else
            install -d -m 0700 -o aionex -g aionex "$course_package_root"
        fi
        exec su-exec aionex "$@"
    fi

    project_reference_source="${PROJECT_EXECUTION_LOCAL_REFERENCE:-}"
    if [ -n "$project_reference_source" ] && [ -d "$project_reference_source" ]; then
        runtime_dir=/run/aionex
        project_reference_runtime="$runtime_dir/phase22b-local-reference"
        install -d -m 0700 -o aionex -g aionex "$runtime_dir"
        rm -rf "$project_reference_runtime"
        cp -a "$project_reference_source" "$project_reference_runtime"
        chown -R aionex:aionex "$project_reference_runtime"
        chmod -R u=rwX,go= "$project_reference_runtime"
        export PROJECT_EXECUTION_LOCAL_REFERENCE="$project_reference_runtime"
    fi

    project_output_root="${PROJECT_EXECUTION_OUTPUT_ROOT:-}"
    if [ -n "$project_output_root" ]; then
        if ! install -d -m 0700 -o aionex -g aionex "$project_output_root" 2>/dev/null; then
            if [ ! -d "$project_output_root" ] || [ ! -r "$project_output_root" ] || [ ! -x "$project_output_root" ] || [ -L "$project_output_root" ]; then
                echo "Unable to prepare private project execution root" >&2
                exit 1
            fi
            project_output_meta="$(stat -c '%a:%u:%g' "$project_output_root")"
            if [ "$project_output_meta" != "700:1000:1000" ]; then
                echo "Private project execution root is not owned or permissioned correctly" >&2
                exit 1
            fi
        fi
    fi

    course_package_root="${ACADEMY_COURSE_PACKAGE_ROOT:-}"
    if [ -n "$course_package_root" ]; then
        if ! install -d -m 0700 -o aionex -g aionex "$course_package_root" 2>/dev/null; then
            if [ ! -d "$course_package_root" ] || [ ! -r "$course_package_root" ] || [ ! -x "$course_package_root" ] || [ -L "$course_package_root" ]; then
                echo "Unable to prepare private academy course package root" >&2
                exit 1
            fi
            course_package_meta="$(stat -c '%a:%u:%g' "$course_package_root")"
            if [ "$course_package_meta" != "700:1000:1000" ]; then
                echo "Private academy course package root is not owned or permissioned correctly" >&2
                exit 1
            fi
        fi
    fi

    project_npm_cache="${PROJECT_EXECUTION_NPM_CACHE:-}"
    if [ -n "$project_npm_cache" ]; then
        install -d -m 0700 -o aionex -g aionex "$project_npm_cache"
    fi

    # Builder plan C1: the jobs volume shared with the network-less
    # project-sandbox container (same aionex uid, no secrets mounted there).
    project_sandbox_jobs="${PROJECT_SANDBOX_JOBS_ROOT:-}"
    if [ -n "$project_sandbox_jobs" ]; then
        install -d -m 0700 -o aionex -g aionex "$project_sandbox_jobs"
    fi

    portal_asset_root="${PORTAL_ASSET_ROOT-/var/lib/aionex/portal-assets}"
    if [ -n "$portal_asset_root" ]; then
        if ! install -d -m 0700 -o aionex -g aionex "$portal_asset_root" 2>/dev/null; then
            if [ ! -d "$portal_asset_root" ] || [ ! -r "$portal_asset_root" ] || [ ! -x "$portal_asset_root" ] || [ -L "$portal_asset_root" ]; then
                echo "Unable to prepare private portal asset root" >&2
                exit 1
            fi
            portal_asset_meta="$(stat -c '%a:%u:%g' "$portal_asset_root")"
            if [ "$portal_asset_meta" != "700:1000:1000" ]; then
                echo "Private portal asset root is not owned or permissioned correctly" >&2
                exit 1
            fi
        fi
    fi

    studio_asset_root="${STUDIO_ASSET_ROOT-/var/lib/aionex/studio-assets}"
    if [ -n "$studio_asset_root" ]; then
        if ! install -d -m 0700 -o aionex -g aionex "$studio_asset_root" 2>/dev/null; then
            if [ ! -d "$studio_asset_root" ] || [ ! -r "$studio_asset_root" ] || [ ! -x "$studio_asset_root" ] || [ -L "$studio_asset_root" ]; then
                echo "Unable to prepare private studio asset root" >&2
                exit 1
            fi
            studio_asset_meta="$(stat -c '%a:%u:%g' "$studio_asset_root")"
            if [ "$studio_asset_meta" != "700:1000:1000" ]; then
                echo "Private studio asset root is not owned or permissioned correctly" >&2
                exit 1
            fi
        fi
    fi

    three_d_storage_root="${THREE_D_STORAGE_ROOT-/var/lib/aionex/three-d-assets}"
    if [ -n "$three_d_storage_root" ]; then
        if ! install -d -m 0700 -o aionex -g aionex "$three_d_storage_root" 2>/dev/null; then
            if [ ! -d "$three_d_storage_root" ] || [ ! -r "$three_d_storage_root" ] || [ -L "$three_d_storage_root" ]; then
                echo "Unable to prepare private 3D storage root" >&2
                exit 1
            fi
        fi
    fi

    audio_song_ingress_root="${AUDIO_SONG_ARTIFACT_BRIDGE_ROOT-/var/lib/aionex/audio-song-provider-ingress}"
    if [ -n "$audio_song_ingress_root" ]; then
        if ! install -d -m 0700 -o aionex -g aionex "$audio_song_ingress_root" 2>/dev/null; then
            if [ ! -d "$audio_song_ingress_root" ] || [ ! -r "$audio_song_ingress_root" ] || [ ! -x "$audio_song_ingress_root" ] || [ -L "$audio_song_ingress_root" ]; then
                echo "Unable to prepare private audio song ingress root" >&2
                exit 1
            fi
            audio_song_ingress_meta="$(stat -c '%a:%u:%g' "$audio_song_ingress_root")"
            if [ "$audio_song_ingress_meta" != "700:1000:1000" ]; then
                echo "Private audio song ingress root is not owned or permissioned correctly" >&2
                exit 1
            fi
        fi
    fi

    media_storage_root="${MEDIA_STORAGE_ROOT-/var/lib/aionex/media-assets}"
    if [ -n "$media_storage_root" ]; then
        if ! install -d -m 0700 -o aionex -g aionex "$media_storage_root" 2>/dev/null; then
            if [ ! -d "$media_storage_root" ] || [ ! -r "$media_storage_root" ] || [ ! -x "$media_storage_root" ] || [ -L "$media_storage_root" ]; then
                echo "Unable to prepare private media asset root" >&2
                exit 1
            fi
            media_storage_meta="$(stat -c '%a:%u:%g' "$media_storage_root")"
            if [ "$media_storage_meta" != "700:1000:1000" ]; then
                echo "Private media asset root is not owned or permissioned correctly" >&2
                exit 1
            fi
        fi
    fi

    mobile_release_root="${MOBILE_RELEASE_ROOT-/var/lib/aionex/mobile-releases}"
    if [ -n "$mobile_release_root" ]; then
        if ! install -d -m 0700 -o aionex -g aionex "$mobile_release_root" 2>/dev/null; then
            if [ ! -d "$mobile_release_root" ] || [ ! -r "$mobile_release_root" ] || [ ! -x "$mobile_release_root" ] || [ -L "$mobile_release_root" ]; then
                echo "Unable to prepare private mobile release root" >&2
                exit 1
            fi
            if [ "${BACKUP_MOBILE_RELEASES_ENABLED:-false}" = "true" ]; then
                mobile_release_meta="$(stat -c '%a:%u:%g' "$mobile_release_root")"
                if [ "$mobile_release_meta" != "700:1000:1000" ]; then
                    echo "Private mobile release root is not owned or permissioned correctly" >&2
                    exit 1
                fi
            fi
        fi
    fi

    security_remediation_root="${SECURITY_REMEDIATION_ROOT:-}"
    if [ -n "$security_remediation_root" ]; then
        if ! install -d -m 0700 -o aionex -g aionex "$security_remediation_root" 2>/dev/null; then
            if [ ! -d "$security_remediation_root" ] || [ ! -r "$security_remediation_root" ] || [ ! -x "$security_remediation_root" ] || [ -L "$security_remediation_root" ]; then
                echo "Unable to prepare private security remediation root" >&2
                exit 1
            fi
            security_remediation_meta="$(stat -c '%a:%u:%g' "$security_remediation_root")"
            if [ "$security_remediation_meta" != "700:1000:1000" ]; then
                echo "Private security remediation root is not owned or permissioned correctly" >&2
                exit 1
            fi
        fi
    fi

    telegram_token_source="${AIOS_TELEGRAM_BOT_TOKEN_FILE:-}"
    if [ -n "$telegram_token_source" ] && [ -f "$telegram_token_source" ]; then
        runtime_dir=/run/aionex
        telegram_token_runtime="$runtime_dir/telegram-bot-token"
        install -d -m 0700 -o aionex -g aionex "$runtime_dir"
        if [ "$telegram_token_source" != "$telegram_token_runtime" ]; then
            install -m 0400 -o aionex -g aionex "$telegram_token_source" "$telegram_token_runtime"
        else
            chown aionex:aionex "$telegram_token_runtime"
            chmod 0400 "$telegram_token_runtime"
        fi
        export AIOS_TELEGRAM_BOT_TOKEN_FILE="$telegram_token_runtime"
    fi

    user_telegram_token_source="${AIOS_USER_TELEGRAM_BOT_TOKEN_FILE:-}"
    if [ -n "$user_telegram_token_source" ] && [ -f "$user_telegram_token_source" ]; then
        runtime_dir=/run/aionex
        user_telegram_token_runtime="$runtime_dir/user-telegram-bot-token"
        install -d -m 0700 -o aionex -g aionex "$runtime_dir"
        if [ "$user_telegram_token_source" != "$user_telegram_token_runtime" ]; then
            install -m 0400 -o aionex -g aionex "$user_telegram_token_source" "$user_telegram_token_runtime"
        else
            chown aionex:aionex "$user_telegram_token_runtime"
            chmod 0400 "$user_telegram_token_runtime"
        fi
        export AIOS_USER_TELEGRAM_BOT_TOKEN_FILE="$user_telegram_token_runtime"
    fi

    exec su-exec aionex "$@"
fi

exec "$@"
