# Text for the Railway template form

Copy each block into the matching field when you publish the template. Railway's form checks that the four headings carrying the template name are spelled exactly like the name, and it strips anything written between angle brackets.

---

## Name

```
AutoClip | Open-Source OpusClip Alternative with Login & API
```

## Short description

```
Long videos to captioned Shorts, Reels and TikToks. Login and REST API.
```

## Category

```
AI/ML
```

## Icon

```
https://raw.githubusercontent.com/jean82290/autoclip-railway/main/assets/icon.png
```

## Service

- Name: `AutoClip`
- Source: GitHub repository `jean82290/autoclip-railway`, branch `main`
- Volume: mount path `/data`
- Public networking: HTTP domain on port `8080`
- Health check path: `/healthz` (also set in `railway.json`)

## Variables

| Name | Default value | Description |
|---|---|---|
| `PORT` | `8080` | Port the public domain routes to. Leave as is. |
| `WEBUI_USERNAME` | `admin` | Login name for the web app. |
| `WEBUI_PASSWORD` | `${{secret(24)}}` | Password for the web app login (generated). Find it later in the service's Variables tab. |
| `AUTOCLIP_ACCESS_KEY` | `${{secret(48)}}` | Key for the REST API (generated). Send it as the x-api-key header or as a Bearer token. |
| `LLM_PROVIDER` | *(empty)* | Optional. AI provider: openai, gemini, deepseek, dashscope, kimi, glm, grok... Can be set later in the web app's Settings. |
| `API_MODEL_NAME` | *(empty)* | Optional. Model name as your provider spells it, e.g. gpt-4o-mini or gemini-2.5-flash. Can be set later in Settings. |
| `API_OPENAI_API_KEY` | *(empty)* | Optional. Key for openai or any OpenAI-compatible provider. Can be set later in Settings. |
| `OPENAI_BASE_URL` | *(empty)* | Optional. Only for an OpenAI-compatible provider other than OpenAI, e.g. https://openrouter.ai/api/v1. |
| `API_GEMINI_API_KEY` | *(empty)* | Optional. Key for gemini. Can be set later in Settings. |
| `UPLOAD_POST_API_KEY` | *(empty)* | Optional. Upload-Post API key, to publish clips to TikTok, Instagram, YouTube Shorts and X. |
| `UPLOAD_POST_USER` | *(empty)* | Optional. Upload-Post profile name that holds your connected accounts. |
| `AUTOCLIP_WORKER_CONCURRENCY` | `2` | How many jobs run at the same time. Lower it to 1 to use less memory. |

## Overview (Markdown)

```markdown
# Deploy and Host AutoClip | Open-Source OpusClip Alternative with Login & API on Railway

AutoClip is an open-source AI video clipper, an alternative to OpusClip. Give it a long video (podcast, interview, course, stream recording) and it finds the best moments, cuts them into short clips with burned-in captions, titles and covers, ready for TikTok, YouTube Shorts and Instagram Reels.

## About Hosting AutoClip | Open-Source OpusClip Alternative with Login & API

This template builds the pinned AutoClip release (v1.7.0) from source and runs the whole stack in one service: the web app and API, the job worker and scheduler, and a private job broker, with a Railway volume at `/data` for your settings, projects and clips.

Things a bare AutoClip deploy gets wrong on a public URL, handled here:

- **Anyone could use it.** AutoClip has no login, so a stranger with the URL could read the API keys saved in its settings and run jobs on your bill. Here it sits behind a login with a generated password, and it works in Safari and on iPhone too.
- **The API would be open.** The REST API is behind a generated key (`x-api-key` header or Bearer token), so n8n, Make or your own code can send videos and fetch clips.
- **It would not fit Railway.** Upstream's Docker setup is five containers sharing folders, which Railway services cannot do. Here the app, the worker, the scheduler and a broker listening on 127.0.0.1 only share one volume in one service.
- **It would forget everything.** Settings, projects and clips live on the volume and survive redeploys. The app runs as an unprivileged user.
- **It would drift.** The release is pinned by commit, so today's deploy and next month's are the same. A third-party interview bundled as an example project is removed.

## Common Use Cases

- Podcasters and YouTubers: turn every long episode into a batch of captioned Shorts, Reels and TikToks
- Agencies and social media managers: clip client interviews, webinars and talks without a per-seat subscription
- Automated content pipelines: send videos from n8n, Make or a script through the REST API and collect the clips
- Course creators: cut lessons into short promotional clips with titles and covers

## Dependencies for AutoClip | Open-Source OpusClip Alternative with Login & API Hosting

- An API key for one AI provider (OpenAI, Gemini, DeepSeek, Qwen, Kimi, GLM, Grok, or any OpenAI-compatible endpoint such as OpenRouter), to pick the moments and write titles
- For videos without subtitles: a cloud speech provider, or local Whisper or SenseVoice installed from the app's Settings
- A Railway volume mounted at `/data` (included)
- Railway Hobby plan or higher: cutting and rendering video needs CPU and a few GB of RAM

### Deployment Dependencies

- AutoClip (MIT): https://github.com/zhouxiaoka/autoclip
- Template source, variables and smoke test: https://github.com/jean82290/autoclip-railway

### Implementation Details

First use:

1. Open the public URL and log in as `admin` with the `WEBUI_PASSWORD` value from the service's Variables tab.
2. In Settings, choose your AI provider, paste its key, press Test connection and save. For videos without subtitles, also pick a speech recognition option there.
3. Upload a video (with its .srt file if you have one) or paste a link, pick your platforms and press Generate.

Send a video through the API (interactive docs at `/docs`):

    curl -X POST "https://YOUR-DOMAIN/api/v1/projects/upload" \
      -H "x-api-key: YOUR_AUTOCLIP_ACCESS_KEY" \
      -F video_file=@episode.mp4 -F project_name="Episode 12"

Then follow `GET /api/v1/projects/PROJECT_ID` until it is completed, list the clips with `GET /api/v1/clips/?project_id=PROJECT_ID` and download each one from `/api/v1/clips/CLIP_ID/download`, with the same header.

Good to know:

- YouTube often refuses downloads from data-centre addresses such as Railway's, so a YouTube link can fail here. Uploading the file always works.
- Uploaded videos and clips stay on the volume until you delete the project. Grow the volume in its settings if you clip a lot.
- A provider saved in the web app's Settings takes precedence over the `LLM_PROVIDER` and `API_*` variables.

This is a community-maintained template, not affiliated with the AutoClip project or with OpusClip. Only clip videos you have the right to reuse.

## Why Deploy AutoClip | Open-Source OpusClip Alternative with Login & API on Railway?

Railway is a singular platform to deploy your infrastructure stack. Railway will host your infrastructure so you don't have to deal with configuration, while allowing you to vertically and horizontally scale it.

By deploying AutoClip on Railway, you are one step closer to supporting a complete full-stack application with minimal burden. Host your servers, databases, AI agents, and more on Railway.
```
