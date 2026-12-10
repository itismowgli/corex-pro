#!/bin/bash
# lib/services/traefik.sh — CoreX Pro v2
# Traefik v3.6 — Reverse Proxy & TLS Termination
#
# CRITICAL NOTES:
#   - loadbalancer.server.port = CONTAINER port, NOT host port
#   - acme.json MUST be chmod 600 or Traefik refuses to start
#   - Uses TLS-ALPN-01 challenge (no port 80 needed for cert issuance)
#   - exposedByDefault=false means only labeled containers are routed
#   - Traefik v3.6+ required for Docker Engine 29+ (API auto-negotiation)
#     Versions before v3.6 hardcode Docker API v1.24, which is rejected
#     by Docker Engine 29+ (minimum API raised to v1.44)
#
# LAN FAST-PATH (v2.4.0):
#   - Self-signed CA generates a wildcard cert for *.DOMAIN
#   - Traefik serves the wildcard cert as the default TLS certificate
#   - LAN clients that trust the CA get valid HTTPS without Let's Encrypt
#   - Let's Encrypt (ACME) still works for internet-facing access
#   - File provider loads the dynamic/ directory: TLS defaults plus any
#     route a service contributes for a backend Traefik cannot discover

# ── Metadata (auto-discovered by wizard) ──────────────────────────────────────
SERVICE_NAME="traefik"
SERVICE_LABEL="Traefik — Reverse Proxy (required for HTTPS routing)"
SERVICE_CATEGORY="core"
SERVICE_REQUIRED=true
SERVICE_UPDATE_POLICY="auto"
SERVICE_NEEDS_DOMAIN=false
SERVICE_NEEDS_EMAIL=true
SERVICE_RAM_MB=128
SERVICE_DISK_GB=1
# UFW rules this service opens, as full `ufw allow` specs. cmd_remove
# revokes them, because leaving a port open with nothing behind it is all
# of the exposure and none of the service.
SERVICE_FIREWALL_SPECS=("80/tcp" "443/tcp")
SERVICE_DESCRIPTION="Automatic HTTPS for all your services. Manages SSL certificates via Let's Encrypt. Required for all domain-based services."

# Uptime Kuma check, seeded by lib/kuma.sh so it is recreated on a fresh
# install rather than living only in Kuma's database. Tab separated:
# name, url, accepted status codes. The name is the key, so changing it
# creates a second monitor and orphans the first.
# 404 is a pass: an unrouted Host reaching Traefik at all is proof
# the proxy is up, which is the only thing this monitor can know.
SERVICE_MONITORS="Traefik (LAN HTTPS)	https://${SERVER_IP:-}	[\"200-299\",\"404\"]"

# ── Private Helpers ───────────────────────────────────────────────────────────

# Generates a self-signed CA and wildcard certificate for *.DOMAIN.
# LAN clients that trust the CA get valid HTTPS for all services without
# relying on Let's Encrypt (which requires TLS-ALPN-01 to reach port 443
# from the internet — often blocked by NAT/ISP on residential connections).
#
# The wildcard cert is loaded as Traefik's DEFAULT TLS certificate via the
# file provider (dynamic/00-tls.yml). Let's Encrypt certs take priority when
# available (ACME resolver is still configured).
_traefik_generate_lan_certs() {
    local dir="${DOCKER_ROOT}/traefik"
    local cert_dir="${dir}/certs"
    local domain="${DOMAIN:-localhost}"

    # Skip if certs already exist and are for the correct domain
    if [[ -f "${cert_dir}/wildcard.crt" ]]; then
        local existing_domain
        existing_domain=$(openssl x509 -in "${cert_dir}/wildcard.crt" \
            -noout -ext subjectAltName 2>/dev/null \
            | grep -oP '\*\.\K[^ ,]+' | head -1) || true
        if [[ "$existing_domain" == "$domain" ]]; then
            log_info "LAN wildcard cert for *.${domain} already exists — skipping"
            return 0
        fi
        log_info "Domain changed — regenerating LAN certs for *.${domain}"
    fi

    mkdir -p "$cert_dir"

    log_info "Generating CoreX Pro CA + wildcard cert for *.${domain}..."

    # ── Step 1: CA key + certificate (10-year lifetime) ──────────────
    openssl genrsa -out "${cert_dir}/ca.key" 4096 2>/dev/null

    openssl req -new -x509 -sha256 -days 3650 \
        -key "${cert_dir}/ca.key" \
        -out "${cert_dir}/ca.crt" \
        -subj "/C=US/ST=Self-Hosted/O=CoreX Pro/CN=CoreX Pro CA" \
        2>/dev/null

    # ── Step 2: Wildcard key + CSR ───────────────────────────────────
    openssl genrsa -out "${cert_dir}/wildcard.key" 4096 2>/dev/null

    openssl req -new -sha256 \
        -key "${cert_dir}/wildcard.key" \
        -out "${cert_dir}/wildcard.csr" \
        -subj "/C=US/ST=Self-Hosted/O=CoreX Pro/CN=*.${domain}" \
        2>/dev/null

    # ── Step 3: Sign wildcard cert with CA (1-year lifetime) ─────────
    # SAN extension is required — modern browsers reject certs without it
    cat > "${cert_dir}/san.ext" << SANEOF
authorityKeyIdentifier=keyid,issuer
basicConstraints=CA:FALSE
keyUsage=digitalSignature,keyEncipherment
extendedKeyUsage=serverAuth
subjectAltName=@alt_names

[alt_names]
DNS.1 = *.${domain}
DNS.2 = ${domain}
SANEOF

    openssl x509 -req -sha256 -days 365 \
        -in "${cert_dir}/wildcard.csr" \
        -CA "${cert_dir}/ca.crt" \
        -CAkey "${cert_dir}/ca.key" \
        -CAcreateserial \
        -out "${cert_dir}/wildcard.crt" \
        -extfile "${cert_dir}/san.ext" \
        2>/dev/null

    # Clean up CSR and extension file (not needed at runtime)
    rm -f "${cert_dir}/wildcard.csr" "${cert_dir}/san.ext" "${cert_dir}/ca.srl"

    chmod 600 "${cert_dir}/ca.key" "${cert_dir}/wildcard.key"

    log_success "LAN certs generated in ${cert_dir}/"
    log_info "  CA cert:       ${cert_dir}/ca.crt (distribute to LAN clients)"
    log_info "  Wildcard cert: ${cert_dir}/wildcard.crt (*.${domain})"
}

# ── Functions ─────────────────────────────────────────────────────────────────

# ── Traefik plugins, read from disk instead of downloaded ────────────────────
# Traefik contacts plugins.traefik.io at every start for anything declared
# under experimental.plugins, and when that call fails it disables plugins
# ENTIRELY. Every router naming one then answers 404 with "invalid middleware
# type or middleware does not exist". Seen here: AdGuard was restarting during
# a repair, Traefik came up in the DNS gap, and grafana and portainer served
# 404 for hours while both containers were healthy the whole time.
#
# Persisting the download cache does not fix it, which was measured rather
# than assumed: with the cache at 3.3MB, stopping AdGuard and restarting
# Traefik reproduced the failure exactly. The call goes out whatever is
# cached.
#
# experimental.localPlugins reads the source from disk and never calls out.
# Measured on a throwaway Traefik 3.6.25 with DNS pointed at an unroutable
# address: "Plugins loaded", middleware enabled, router enabled. The same
# container with experimental.plugins under the same dead DNS produced the
# 404 above, so both halves of the claim are tested rather than one.
TRAEFIK_PLUGIN_MODULE="github.com/sablierapp/sablier-traefik-plugin"

_traefik_local_plugin_dir() {
    echo "${DOCKER_ROOT}/traefik/plugins-local/src/${TRAEFIK_PLUGIN_MODULE}"
}

# Whether the vendored source is really on disk. Traefik refuses to START on a
# localPlugins entry it cannot read, and a Traefik that does not start takes
# every route down rather than two, so the config generator asks this before
# writing the block instead of assuming the copy worked.
_traefik_local_plugin_present() {
    local d
    d=$(_traefik_local_plugin_dir)
    [[ -f "${d}/.traefik.yml" && -f "${d}/main.go" && -f "${d}/go.mod" ]]
}

# Copy the vendored plugin tree into place. vendor/traefik-plugins mirrors the
# layout Traefik expects under /plugins-local/src, so this stays a plain copy
# and a second plugin needs no code here.
_traefik_install_local_plugin() {
    local src="${SCRIPT_DIR:-/opt/corex-pro}/vendor/traefik-plugins"
    local dest="${DOCKER_ROOT}/traefik/plugins-local/src"
    [[ -d "$src" ]] || return 1
    mkdir -p "$dest" || return 1
    cp -r "${src}/." "${dest}/" || return 1
    _traefik_local_plugin_present
}

traefik_dirs() {
    mkdir -p "${DOCKER_ROOT}/traefik"
    mkdir -p "${DOCKER_ROOT}/traefik/certs"
    # Must exist before the bind mount, or Docker creates it as root-owned and
    # Traefik cannot write a plugin it downloaded on the fallback path.
    mkdir -p "${DOCKER_ROOT}/traefik/plugins-storage"
    # The plugin source arrives here. A file that has to be fetched or copied
    # belongs in _dirs and not in config generation, which repair runs and
    # which has to stay free of anything that can fail or hang. Quiet on
    # failure: _traefik_write_configs says so where it matters, which is only
    # when a cold-start service is actually configured.
    _traefik_install_local_plugin || true
}

traefik_firewall() {
    ufw allow 80/tcp   comment 'HTTP (Traefik redirects to HTTPS)' 2>/dev/null || true
    ufw allow 443/tcp  comment 'HTTPS (Traefik TLS termination)'   2>/dev/null || true
    # Port 8080 (Traefik dashboard) is bound to localhost only — no UFW rule needed
}

# ── _traefik_cf_token ─────────────────────────────────────────────────────────
# Resolve the Cloudflare DNS API token, in order of preference:
#
#   1. $CLOUDFLARE_DNS_API_TOKEN from the environment (a fresh token wins)
#   2. ${DOCKER_ROOT}/traefik/.cf-dns-token, the persisted copy
#   3. CF_DNS_API_TOKEN in an existing docker-compose.yml
#
# The token used to live only in the environment of whoever ran the command.
# Since repair regenerates traefik.yml unconditionally, a repair run without
# that variable exported rewrote the resolver back to tlsChallenge and restored
# the wildcard defaultCertificate, undoing the DNS-01 setup entirely.
#
# The regression is close to invisible. Certificates already in acme.json keep
# being served, so nothing appears broken until a NEW hostname is added: that
# one gets the self-signed CoreX CA wildcard and a browser warning while every
# other service still shows a valid certificate. That is exactly what happened
# when coolify.DOMAIN was added.
#
# Printing nothing means there is no token, which is a real state: without one,
# tlsChallenge is the only challenge available.
_traefik_cf_token() {
    local dir="${DOCKER_ROOT}/traefik"
    local token_file="${dir}/.cf-dns-token"
    local token=""

    if [[ -n "${CLOUDFLARE_DNS_API_TOKEN:-}" ]]; then
        token="$CLOUDFLARE_DNS_API_TOKEN"
    elif [[ -s "$token_file" ]]; then
        token=$(cat "$token_file")
    elif [[ -f "${dir}/docker-compose.yml" ]]; then
        token=$(grep -m1 -oE 'CF_DNS_API_TOKEN: *"[^"]+"' "${dir}/docker-compose.yml" 2>/dev/null \
            | sed 's/.*: *"//;s/"$//')
    fi

    [[ -z "$token" ]] && return 0

    mkdir -p "$dir"
    if [[ ! -s "$token_file" ]] || [[ "$(cat "$token_file")" != "$token" ]]; then
        printf '%s\n' "$token" > "$token_file"
        chmod 600 "$token_file"
    fi
    printf '%s' "$token"
}

# ── Generated Traefik configuration ───────────────────────────────────────────
# Writes traefik.yml and dynamic.yml. Called UNCONDITIONALLY from both deploy
# and repair.
#
# Previously traefik.yml was written only by deploy and dynamic.yml only when
# missing, so neither ever changed on an existing install. Observed in the
# field: a months-old dynamic.yml still pointed defaultCertificate at
# "/certs/${DOMAIN}.crt" from an earlier naming scheme. That file no longer
# exists, so Traefik silently fell back to its built-in "TRAEFIK DEFAULT CERT"
# placeholder and every LAN browser showed ERR_CERT_AUTHORITY_INVALID. Both
# files are generated, not user-edited, so regenerating them is always correct.
_traefik_write_configs() {
    local dir="${DOCKER_ROOT}/traefik"

    # ── ACME requires an account email ───────────────────────────────────
    # Let's Encrypt will not register an account without one, so an empty
    # value produces `email: ""` and Traefik then never requests a single
    # certificate — silently. No error, no ACME attempt, just the fallback
    # cert and a browser warning, which is very hard to trace back here.
    #
    # This bit in practice: state.json had an empty email, so regenerating
    # traefik.yml replaced a previously working address with "". Preserve
    # whatever is already in the file rather than overwrite it with nothing.
    local acme_email="${EMAIL:-}"
    if [[ -z "$acme_email" && -f "${dir}/traefik.yml" ]]; then
        acme_email=$(grep -m1 -E '^\s+email:' "${dir}/traefik.yml" 2>/dev/null \
            | sed 's/.*email:[[:space:]]*"\?\([^"]*\)"\?.*/\1/')
        [[ -n "$acme_email" ]] && \
            log_warning "EMAIL not set — keeping existing ACME email: ${acme_email}"
    fi
    if [[ -z "$acme_email" ]]; then
        log_warning "No ACME email available. Let's Encrypt cannot issue certificates"
        echo "    without one, and Traefik will fail silently — it simply never"
        echo "    requests a certificate. Set it and repair:"
        echo "      sudo EMAIL=you@example.com bash corex-manage.sh repair traefik"
        echo "    Persist it so future repairs keep it:"
        echo "      corex manage status   # check state.json has an email"
    fi

    # ── ACME challenge selection ─────────────────────────────────────────
    # TLS-ALPN-01 (tlsChallenge) requires Let's Encrypt to reach port 443
    # from the internet. Most residential ISPs block 80/443 inbound, and
    # CGNAT makes it impossible regardless — so for a large share of CoreX's
    # target users it can never succeed. It then burns through Let's
    # Encrypt's "5 failed authorizations per hostname per hour" limit and
    # starts returning 429, which looks like a different problem entirely.
    #
    # DNS-01 needs no inbound connectivity at all: Traefik proves control by
    # writing a TXT record through the Cloudflare API. It also supports
    # wildcards. So when a Cloudflare DNS token is available, prefer it.
    # Resolve once. Both the challenge type and the default certificate store
    # depend on whether a token exists.
    local cf_token
    cf_token=$(_traefik_cf_token)

    # One wildcard certificate for every route, when DNS-01 is available.
    #
    # Let's Encrypt publishes every certificate it issues to the public
    # Certificate Transparency logs, so a per-hostname certificate announces
    # that hostname to anyone reading crt.sh. Eleven certificates meant eleven
    # names advertised. A wildcard names only *.DOMAIN, so the individual
    # subdomains never appear.
    #
    # It removes two other problems as a side effect. A newly added hostname is
    # covered immediately with no ACME round trip, which is what left Coolify
    # on the self-signed CA when it was added. And there is one certificate to
    # renew rather than one per service, so a per-hostname rate limit cannot be
    # reached.
    #
    # Only possible with DNS-01: proving control of *.DOMAIN requires writing a
    # TXT record, and tlsChallenge cannot do it. Without a token this stays
    # empty and per-hostname issuance continues.
    local wildcard_block=""
    if [[ -n "$cf_token" && -n "${DOMAIN:-}" ]]; then
        wildcard_block="      tls:
        certResolver: myresolver
        domains:
          - main: \"${DOMAIN}\"
            sans:
              - \"*.${DOMAIN}\"
"
        log_info "TLS: one wildcard certificate for *.${DOMAIN} (keeps subdomains out of CT logs)"
    fi

    local acme_challenge
    if [[ -n "$cf_token" ]]; then
        acme_challenge=$(cat << 'ACMEEOF'
      dnsChallenge:
        provider: cloudflare
        resolvers:
          - "1.1.1.1:53"
          - "8.8.8.8:53"
ACMEEOF
)
        log_info "ACME: DNS-01 via Cloudflare (works behind blocked ports/CGNAT)"
    else
        acme_challenge="      tlsChallenge: {}"
        log_warning "ACME: TLS-ALPN-01 — requires inbound port 443 from the internet."
        echo "    If your ISP blocks 443 or you are behind CGNAT, Let's Encrypt"
        echo "    cannot validate and browsers will warn about the fallback cert."
        echo "    Set CLOUDFLARE_DNS_API_TOKEN to use DNS-01 instead:"
        echo "      dash.cloudflare.com → My Profile → API Tokens → Create Token"
        echo "      Template 'Edit zone DNS', scoped to your zone."
    fi

    # ── Static config: entrypoints, providers, certificate resolvers ───
    cat > "${dir}/traefik.yml" << TEOF
# Traefik defaults to log level ERROR, which hides ALL ACME activity —
# including the reason a certificate was never requested. A misconfigured
# resolver then presents only as a browser warning with an empty log, which is
# close to undiagnosable. INFO is quiet in normal operation (a handful of lines
# at startup) and is the difference between a five-minute fix and an afternoon.
log:
  level: INFO
api:
  dashboard: true
  # insecure mode binds to the 'traefik' entrypoint (127.0.0.1:8080)
  # Docker publishes 127.0.0.1:8080 → localhost only; no external access
  insecure: true
entryPoints:
  traefik:
    # Bind to all interfaces INSIDE the container, not the container's
    # loopback. Docker publishes to a container's external interface, so an
    # entrypoint on 127.0.0.1 can never receive a published connection — the
    # dashboard and API were unreachable with "connection reset by peer".
    # Exposure is restricted by the publish itself: "127.0.0.1:8080:8080" in
    # the compose keeps it on the host's loopback only, which is the same
    # security posture but actually works.
    address: ":8080"
  web:
    address: ":80"
    http:
      redirections:
        entryPoint:
          to: websecure
          scheme: https
  websecure:
    address: ":443"
    http:
      middlewares:
        # Applied to every router on this entrypoint, including services added
        # later, which is the point: a per-service opt-in would be one
        # forgotten label away from a hostname being indexable.
        - noindex@file
${wildcard_block}    transport:
      respondingTimeouts:
        readTimeout: "0s"
        writeTimeout: "0s"
        idleTimeout: "300s"
providers:
  docker:
    endpoint: "unix:///var/run/docker.sock"
    exposedByDefault: false
    network: proxy-net
  file:
    # A directory, not a single file, so a service that Traefik cannot
    # discover through Docker labels can contribute its own route. Coolify is
    # the case in point: it runs on its own Docker network with no route to
    # proxy-net, so it is reachable only by address, which a label cannot
    # express. Each such service drops one file in here.
    directory: /dynamic
    watch: true
certificatesResolvers:
  myresolver:
    acme:
${acme_challenge}
      email: "${acme_email}"
      storage: /acme.json
TEOF
    if declare -f state_get >/dev/null &&
       { [[ "$(state_get cold_portainer 2>/dev/null)" == true ]] ||
         [[ "$(state_get cold_grafana 2>/dev/null)" == true ]]; }; then
        if _traefik_local_plugin_present; then
            cat >> "${dir}/traefik.yml" <<PLUGIN
experimental:
  localPlugins:
    sablier:
      moduleName: ${TRAEFIK_PLUGIN_MODULE}
PLUGIN
        else
            # The download path, kept only as a fallback. It is what produced
            # the 404 outage, so it is announced rather than used quietly.
            log_warning "Traefik plugin source missing, so the plugin is downloaded at every start"
            echo "    A failed download disables plugins entirely and the"
            echo "    cold-start services answer 404 until Traefik is restarted."
            echo "    Restore the local copy:"
            echo "      sudo bash corex-manage.sh repair traefik"
            cat >> "${dir}/traefik.yml" <<PLUGIN
experimental:
  plugins:
    sablier:
      moduleName: ${TRAEFIK_PLUGIN_MODULE}
      version: v1.3.0
PLUGIN
        fi
    fi

    # ── Default certificate: ONLY when ACME cannot work ────────────────
    # A defaultCertificate for *.DOMAIN matches every route, so Traefik TLS
    # resolution always succeeds and the certResolver is NEVER invoked: no
    # ACME request, no error, nothing in the log. Measured on a live server,
    # removing this block caused DNS-01 to issue 10 certificates within
    # seconds after months of issuing none.
    #
    # The self-signed wildcard is therefore a FALLBACK, for installs where
    # ACME is impossible (no DNS token and inbound 443 blocked). Where ACME
    # can work, publicly-valid certificates are strictly better: no per-device
    # CA trust, and they work on phones and for shared links.
    local tls_default_block
    if [[ -n "$cf_token" ]]; then
        tls_default_block="tls:
  options:
    default:
      minVersion: VersionTLS12"
        log_info "TLS: no self-signed default; ACME certificates cover all routes"
    else
        tls_default_block="tls:
  options:
    default:
      minVersion: VersionTLS12
  stores:
    default:
      defaultCertificate:
        certFile: /certs/wildcard.crt
        keyFile: /certs/wildcard.key"
        log_info "TLS: self-signed wildcard default; trust the CA on LAN clients"
    fi

    # ── Dynamic config ─────────────────────────────────────────────────
    # Traefik uses this as the fallback cert when no ACME cert matches.
    # LAN clients hitting *.DOMAIN via AdGuard DNS rewrite get a valid
    # cert (once the CA is trusted on the client device).
    #
    # serversTransports.insecure-backend exists for services that speak HTTPS
    # internally with a self-signed certificate. Portainer is the case in
    # point: its cert is issued for 0.0.0.0, so Traefik's verification fails
    # against the container IP and every request returns
    #
    #   500 Internal Server Error
    #   tls: failed to verify certificate: x509: certificate is valid for
    #   0.0.0.0, not 172.18.0.6
    #
    # which reads like a Portainer fault even though Portainer answers 200 on
    # 9443 directly. A serversTransport cannot be declared with Docker labels
    # in Traefik v3, so it has to live here in the file provider; the service
    # then opts in with
    # traefik.http.services.<name>.loadbalancer.serverstransport=insecure-backend@file
    #
    # Scoped deliberately: setting serversTransport.insecureSkipVerify in
    # traefik.yml would disable backend verification for every route.
    mkdir -p "${dir}/dynamic"
    cat > "${dir}/dynamic/00-tls.yml" << DYEOF
${tls_default_block}

http:
  serversTransports:
    insecure-backend:
      insecureSkipVerify: true
  middlewares:
    # Keep every hostname out of search results.
    #
    # X-Robots-Tag is the directive that actually prevents indexing, and it is
    # attached to the websecure entrypoint so it covers every route without a
    # per-service label to forget. robots.txt is a weaker control and not a
    # substitute: it asks a crawler not to fetch a URL, but a URL it never
    # fetched can still be indexed from an external link, listed with no
    # snippet. noindex is the instruction that removes it.
    #
    #   noindex        do not list this URL
    #   nofollow       do not follow links found here
    #   noarchive      no cached copy
    #   nosnippet      no text excerpt
    #   noimageindex   images here are not indexed either
    #   notranslate    no "translate this page" offer
    #
    # Honoured by Google and Bing. It is a request, not enforcement: a crawler
    # that ignores it is unaffected, so this is not a substitute for
    # authentication on anything private.
    noindex:
      headers:
        customResponseHeaders:
          X-Robots-Tag: "noindex, nofollow, noarchive, nosnippet, noimageindex, notranslate"
DYEOF

    # The provider reads the directory now, so a leftover single file is dead
    # weight that still looks authoritative to anyone reading the config.
    rm -f "${dir}/dynamic.yml"
}

_traefik_write_compose() {
    local dir="${DOCKER_ROOT}/traefik"
    local cf_token
    cf_token=$(_traefik_cf_token)
    cat > "${dir}/docker-compose.yml" << DCEOF
services:
  traefik:
    image: traefik:v3.6
    container_name: traefik
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
      - "127.0.0.1:8080:8080"
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock:ro
      - ./traefik.yml:/traefik.yml:ro
      - ./dynamic:/dynamic:ro
      - ./acme.json:/acme.json
      - ./certs:/certs:ro
      # The plugin source, read by experimental.localPlugins. This is what
      # makes startup independent of DNS and of plugins.traefik.io: see the
      # comment above _traefik_local_plugin_dir for what the download path
      # cost and how both halves were measured.
      - ./plugins-local:/plugins-local:ro
      # Traefik's download cache. Used only on the fallback path, where the
      # vendored source is absent. Kept mounted so that path still works and
      # stays inspectable; persisting it was once believed to fix the outage
      # above and measurably does not.
      - ./plugins-storage:/plugins-storage
    environment:
      # Traefik's Cloudflare DNS-01 provider reads this. Empty when no token
      # is configured, in which case tlsChallenge is used instead.
      CF_DNS_API_TOKEN: "${cf_token}"
    networks: [proxy-net]
    security_opt: ["no-new-privileges:true"]
    deploy:
      resources:
        limits:
          memory: 256m
          cpus: "0.5"
        reservations:
          memory: 64m
networks:
  proxy-net: { external: true }
DCEOF
}

traefik_deploy() {
    traefik_dirs
    local dir="${DOCKER_ROOT}/traefik"

    # acme.json must exist with chmod 600 before container starts
    touch "${dir}/acme.json" && chmod 600 "${dir}/acme.json"

    # Generate self-signed CA + wildcard cert for LAN HTTPS
    _traefik_generate_lan_certs

    _traefik_write_configs

    _traefik_write_compose

    docker compose -f "${dir}/docker-compose.yml" up -d \
        || log_warning "Traefik may not have started — check: docker ps"
    state_service_installed "traefik"
    log_success "Traefik deployed (80→443, dashboard:8080)"
}

traefik_destroy() {
    local dir="${DOCKER_ROOT}/traefik"
    [[ -f "${dir}/docker-compose.yml" ]] && \
        docker compose -f "${dir}/docker-compose.yml" down
    state_service_removed "traefik"
}

traefik_status() {
    if container_running "traefik"; then echo "HEALTHY"
    elif container_exists "traefik"; then echo "UNHEALTHY"
    else echo "MISSING"; fi
}

traefik_repair() {
    traefik_dirs
    local dir="${DOCKER_ROOT}/traefik"

    # Regenerate the compose file. This module is the clearest example of why
    # it matters: the dashboard publish was changed to "127.0.0.1:8080:8080"
    # in code, but every existing install kept the old "8080:8080" binding —
    # exposing the Traefik dashboard, and therefore the whole routing table,
    # to the LAN. Docker's published ports bypass UFW, so the firewall did not
    # cover it either. Without regenerating here that fix reached nobody.
    _traefik_write_compose

    # Regenerate LAN certs if missing (e.g. after manual cleanup)
    _traefik_generate_lan_certs

    # Always regenerate traefik.yml and dynamic.yml. Doing this only when the
    # file was missing meant a stale config survived forever — which is how an
    # install ended up serving Traefik's placeholder certificate.
    _traefik_write_configs

    [[ -f "${dir}/docker-compose.yml" ]] && \
        docker compose -f "${dir}/docker-compose.yml" up -d --force-recreate
}

traefik_credentials() {
    echo "Traefik Dashboard: http://127.0.0.1:8080 (localhost only — SSH tunnel to access remotely)"
    echo "  SSH tunnel: ssh -L 8080:localhost:8080 user@${SERVER_IP} then open http://localhost:8080"
    if [[ -f "${DOCKER_ROOT}/traefik/certs/ca.crt" ]]; then
        echo "LAN CA cert: ${DOCKER_ROOT}/traefik/certs/ca.crt (trust on client devices for HTTPS)"
    fi
}
