#---------------------------------------------------------------------------------
# Build node_modules dependencies using Bun image
#---------------------------------------------------------------------------------
FROM docker.io/oven/bun:1 AS bun
WORKDIR /app
COPY package.json bun.lock* /app/
COPY patches /app/patches/
# required for next step building
ENV DSFR_ACCEPT_LICENSE='1'
RUN bun install --frozen-lockfile --production
#--------------------------------------------------
# Builder
# Intermediate container to bundle all gems
# Building gems requires dev librairies we don't need in production container
#--------------------------------------------------
FROM ruby:3.4.5-slim AS base
# Avoid warnings by switching to noninteractive
ARG DEBIAN_FRONTEND=noninteractive

FROM base AS builder
RUN /usr/bin/apt-get update && \
    /usr/bin/apt-get install --no-install-recommends -y curl build-essential git libpq-dev libicu-dev zlib1g-dev libyaml-dev gnupg zip && \
    (curl -sL "https://deb.nodesource.com/setup_22.x" | bash -) && \
    /usr/bin/apt-get install -y nodejs && \
    /usr/bin/apt-get clean && \
    rm -rf /var/lib/apt/lists/*
ENV INSTALL_PATH=/app
RUN mkdir -p ${INSTALL_PATH}
WORKDIR ${INSTALL_PATH}
COPY Gemfile Gemfile.lock ${INSTALL_PATH}/

# sassc https://github.com/sass/sassc-ruby/issues/146#issuecomment-608489863
RUN bundle config specific_platform x86_64-linux && \
    bundle config build.sassc --disable-march-tune-native && \
    bundle config deployment true && \
    bundle config without "development test" && \
    bundle install

#---------------------------------------------------------------------------------
#  App/Worker container
#---------------------------------------------------------------------------------
FROM base AS preprod
ENV APP_PATH="/app"
ENV PATH="${PATH}:${APP_PATH}/.bun/bin"

#----- minimum set of packages
RUN /usr/bin/apt-get update && \
    /usr/bin/apt-get install --no-install-recommends -y curl git postgresql-client libicu76 poppler-utils imagemagick ghostscript gnupg unzip && \
    (curl -sL "https://deb.nodesource.com/setup_22.x" | bash -) && \
    /usr/bin/apt-get install -y nodejs && \
    /usr/bin/apt-get clean && \
    rm -rf /var/lib/apt/lists/*

RUN adduser --disabled-password --home ${APP_PATH} userapp
USER userapp
WORKDIR ${APP_PATH}

ADD ./image_magick_policy.xml /etc/ImageMagick-6/policy.xml

FROM preprod AS prod
#----- Building js dependencies (node_modules)
RUN (curl -fsSL https://bun.sh/install | bash)
COPY ./package.json ./bun.lock* ${APP_PATH}
COPY ./patches ${APP_PATH}/patches/
COPY --chown=userapp:userapp --from=bun /app/node_modules ${APP_PATH}/node_modules
RUN ${APP_PATH}/.bun/bin/bun install --production

#----- Bundle gems: copy from builder container the dependency gems
#cf https://imagetragick.com/
COPY --chown=userapp:userapp --from=builder /app ${APP_PATH}/

RUN bundle config specific_platform x86_64-linux && \
    bundle config build.sassc --disable-march-tune-native && \
    bundle config deployment true && \
    bundle config without "development test" && \
    bundle install

COPY --chown=userapp:userapp . ${APP_PATH}
RUN chmod a+x $APP_PATH/app/lib/*.sh

# required at next step
ENV \
    ACTIVE_STORAGE_SERVICE="local" \
    API_ADRESSE_URL="https://data.geopf.fr/geocodage"" \
    API_EDUCATION_URL="https://data.education.gouv.fr/api/records/1.0" \
    API_ENTREPRISE_DEFAULT_SIRET="put_your_own_siret" \
    API_ENTREPRISE_KEY="" \
    API_GEO_DEGRADED_MODE="enabled" \
    API_GEO_URL="https://geo.api.gouv.fr" \
    API_TOKEN_MAX_LIFETIME_IN_DAYS="365" \
    APP_HOST="localhost:3000" \
    AR_ENCRYPTION_KEY_DERIVATION_SALT="" \
    AR_ENCRYPTION_PRIMARY_KEY="" \
    CLAMAV_ENABLED="disabled" \
    DB_DATABASE="tps" \
    DB_HOST="postgres" \
    DB_PASSWORD="tps_development" \
    DB_POOL="" \
    DB_USERNAME="tps_development" \
    DB_PORT="5432" \
    DS_PROXY_URL="" \
    DSFR_ACCEPT_LICENSE="1" \
    FOG_OPENSTACK_API_KEY="" \
    FOG_OPENSTACK_REGION="" \
    FOG_OPENSTACK_URL="" \
    FOG_OPENSTACK_USERNAME="" \
    GRAPHQL_MAX_COMPLEXITY="60000" \
    INVISIBLE_CAPTCHA_SECRET="kikooloool" \
    LOGRAGE_ENABLED="disabled" \
    LOGRAGE_SOURCE="tps_local" \
    SECRET_KEY_BASE="for production read above and generate a real secret!" \
    SENTRY_CURRENT_ENV="development" \
    SENTRY_DSN_JS="" \
    SENTRY_DSN_RAILS="" \
    SENTRY_ENABLED="disabled" \
    SKYLIGHT_AUTHENTICATION_KEY="" \
    STRICT_EMAIL_VALIDATION_STARTS_ON="2024-02-19" \
    UNIVERSIGN_API_URL="https://ws.universign.eu/tsa/post/" \
    UNIVERSIGN_USERPWD="" \
    TRUSTED_NETWORKS="" \
    WEASYPRINT_URL="http://127.0.0.1:5000/pdf"

#----- Precompile assets
RUN RAILS_ENV=production NODE_OPTIONS=--max-old-space-size=4000 bundle exec rails assets:precompile --trace

# add .dockerignore instead of rm or be more selective during building
RUN rm -rf CONTRIBUTING.fr.md  CONTRIBUTING.md  README.fr.md  README.md  SECURITY.md LICENSE.txt image_magick_policy.xml doc codecov.yml bors.toml Guardfile Procfile.dev Dockerfile eslint.config.ts bun.lock .bun .ruby-version .gpg_authorized_keys .github .rspec .gitignore .env.test vitest.config.ts .simplecov .haml-lint.yml .gitattributes .editorconfig .rubocop.yml node_modules .erdconfig vite.config.ts log package.json v postcss.config.js magidoc.mjs tsconfig.json publiccode.yml .env

#---------------------------------------------------------------------------------
#  App/Worker container-slim
#---------------------------------------------------------------------------------
FROM preprod AS prod-slim
# copy bundle config
COPY --chown=userapp:userapp --from=prod /usr/local/bundle/config /usr/local/bundle/config
# copy 'slim' app folder 
COPY --chown=userapp:userapp --from=prod ${APP_PATH}/ ${APP_PATH}/

# Runtime user compatibility for both OpenShift and Kubernetes
USER root
RUN chgrp -R 0 ${APP_PATH}/ && \
    chmod -R g=u ${APP_PATH}/
USER userapp

EXPOSE 3000
# Set PATH here so a runtime override (Helm, --env-file) cannot hide "bundle"
ENTRYPOINT ["/usr/bin/env", "PATH=/usr/local/bundle/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:/app/.bun/bin", "/app/app/lib/docker-entry-point.sh"]
CMD ["rails", "server", "-b", "0.0.0.0"]
