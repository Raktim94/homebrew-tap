class Orderrestro < Formula
  desc "Free self-hosted restaurant POS and management (runs in Docker)"
  homepage "https://orderrestro.nodedr.com/"
  url "https://github.com/Raktim94/orderrestro/archive/refs/tags/v1.58.2.tar.gz"
  sha256 "6c93b94cc500832009b99d9a002044fa584f499361c9c30e704d56c8b17c0207"
  license "AGPL-3.0-only"

  on_macos do
    depends_on "colima"
    depends_on "docker"
    depends_on "docker-compose"
  end

  def install
    compose = File.read("packaging/deb/docker-compose.yml").gsub("@VERSION@", version.to_s)
    compose.gsub!("/etc/nodedr-orderrestro/nodedr-orderrestro.env", "~/.orderrestro/env")
    if OS.mac?
      # USB printer passthrough is Linux only; network printers work on a Mac.
      compose = compose.gsub(%r{^\s+- /dev/bus/usb:.*\n}, "").gsub(/^\s+device_cgroup_rules:\n(\s+- .*\n)+/, "")
    end
    (pkgshare/"docker-compose.yml").write compose

    (bin/"orderrestro").write <<~SH
      #!/bin/bash
      set -euo pipefail
      VERSION="#{version}"
      COMPOSE_FILE="#{opt_pkgshare}/docker-compose.yml"
      DIR="$HOME/.orderrestro"
      ENVF="$DIR/env"

      usage() {
        cat <<USAGE
      Usage: orderrestro <command>
        start    download (first time) and start OrderRestro at http://localhost:1995
        stop     stop it; your data is kept
        status   show whether it is running
        logs     follow the logs
        token    print the first-run setup token
        version  print the version
      Upgrade: brew upgrade orderrestro && orderrestro start
      USAGE
      }

      need_docker() {
        docker info >/dev/null 2>&1 && return 0
        if [ "$(uname)" = Darwin ] && command -v colima >/dev/null; then
          echo "Starting Docker (Colima)..."
          colima start
        fi
        docker info >/dev/null 2>&1 || { echo "Docker is not running. Start Docker and try again." >&2; exit 1; }
      }

      settings() {
        [ -f "$ENVF" ] && return 0
        mkdir -p "$DIR"
        (umask 077
         printf 'POSTGRES_PASSWORD=%s\\nHOST_PORT=1995\\nFRONTEND_ORIGIN=http://localhost:1995\\nCOOKIE_SECURE=false\\n' \\
           "$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \\n')" > "$ENVF")
      }

      dc() {
        if docker compose version >/dev/null 2>&1; then
          docker compose --project-name nodedr-orderrestro --env-file "$ENVF" -f "$COMPOSE_FILE" "$@"
        else
          docker-compose --project-name nodedr-orderrestro --env-file "$ENVF" -f "$COMPOSE_FILE" "$@"
        fi
      }

      case "${1:-help}" in
        start)
          need_docker; settings
          dc up -d --remove-orphans
          port="$(sed -n 's/^HOST_PORT=//p' "$ENVF" | tail -n 1)"
          echo "Waiting for OrderRestro..."
          for _ in $(seq 1 120); do
            if curl -fsS -o /dev/null "http://127.0.0.1:${port:-1995}/api/health"; then
              echo "Ready: http://localhost:${port:-1995}   (setup token: orderrestro token)"; exit 0
            fi 2>/dev/null
            sleep 5
          done
          echo "It did not answer yet. See: orderrestro logs" >&2; exit 1 ;;
        stop)    need_docker; settings; dc down ;;
        status)  need_docker; settings; dc ps ;;
        logs)    need_docker; settings; dc logs -f --tail 100 ;;
        token)   need_docker; docker exec nodedr-orderrestro-backend cat /data/state/setup-token; echo ;;
        version) echo "$VERSION" ;;
        help|-h|--help) usage ;;
        *) usage >&2; exit 2 ;;
      esac
    SH
  end

  def caveats
    <<~EOS
      Start it with:  orderrestro start
      Settings are in ~/.orderrestro/env. Your data lives in Docker volumes; uninstalling keeps it.
    EOS
  end

  test do
    assert_match "Usage: orderrestro", shell_output("#{bin}/orderrestro help")
    assert_equal version.to_s, shell_output("#{bin}/orderrestro version").strip
  end
end
