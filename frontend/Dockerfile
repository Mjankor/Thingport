# No --platform=$BUILDPLATFORM here: the classic builder (Synology's Container Manager, Docker without
# BuildKit) leaves BUILDPLATFORM empty and refuses the build with "failed to parse platform". Without it, a
# cross-platform BuildKit build runs this stage under emulation for the other architecture, which is slower.
FROM node:24-alpine AS dependencies
WORKDIR /app
COPY package*.json ./
RUN npm ci --no-audit --no-fund

# No test stage: the classic builder runs every stage before the one it builds, and the tests read
# ../providers, which isn't in this build context. The tests run natively in frontend-image.yml's verify job.
FROM dependencies AS build
# Set by build-image.yml to the commit that triggered this image's build. Vite inlines any
# VITE_-prefixed env var into the bundle at build time, so the running app can report its own
# commit to AdminSettingsPage's update checker -- see backend/Dockerfile's matching GIT_SHA for
# why this is compared against the latest commit touching frontend/, not raw main HEAD.
ARG GIT_SHA=unknown
ENV VITE_GIT_SHA=$GIT_SHA
COPY . .
RUN npm run build

# ─── Production image (nginx) ─────────────────────────────────────────────────
# The frontend always calls same-origin /api/*; nginx reverse-proxies that to the backend
# container over the compose network (see nginx.conf). No build-time API URL needed.
FROM nginx:1.30-alpine AS runtime

# The most one upload may carry, in MB: compose passes the UPLOAD_MAX_MB in .env, which the backend reads too.
ENV UPLOAD_MAX_MB=512
COPY nginx.conf /etc/nginx/thingport/default.conf.template
COPY upload-limit.sh /docker-entrypoint.d/40-thingport-upload-limit.sh
# Written once here as well, so the config is whole where the script can't write it when the container starts.
RUN chmod 755 /docker-entrypoint.d/40-thingport-upload-limit.sh && /docker-entrypoint.d/40-thingport-upload-limit.sh
COPY --from=build /app/dist /usr/share/nginx/html

EXPOSE 80

CMD ["nginx", "-g", "daemon off;"]
