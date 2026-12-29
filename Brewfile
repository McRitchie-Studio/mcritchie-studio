# Brewfile: the Homebrew toolchain of the McRitchie ecosystem.
#
# bin/ecosystem-build Phase 1 runs `brew bundle install --no-upgrade` on this
# file, then checks each package by name. This is the ONE list: add a tool the
# system needs here, and nowhere else. By hand:
#
#   brew bundle install --no-upgrade --file=Brewfile
#
# Not here, on purpose:
#   - Google Chrome. The cask refuses to install over a Chrome that was put in
#     /Applications by hand, so Phase 1 checks for the app itself.
#   - Node, Rust, the Solana CLI and Anchor. Phase 2 installs them (mise,
#     rustup, the Anza installer, cargo) at the versions the programs pin.

tap "heroku/brew"
tap "stripe/stripe-cli"

# Languages and services the Rails apps run on
brew "ruby@3.3"        # Ruby 3.3 with the whole stdlib; never mise's Ruby (it skips the socket extension)
brew "mise"            # Node only
brew "postgresql@14"
brew "redis"           # Sidekiq, and every desk stack
brew "libpq"           # the pg gem builds against it

# Source control, deploys, credentials
brew "gh"
brew "heroku/brew/heroku"
cask "1password-cli"   # `op`
brew "jq"              # the Phase 4 vault guard reads `op` output with it
brew "gitleaks"        # the secret scan
brew "direnv"

# Media and documents
brew "ffmpeg"
brew "imagemagick"     # the engine's ImageCache
brew "poppler"         # pdftotext, pdftoppm

# Backups, storage, providers
brew "rclone"          # bin/agents-backup and the R2 backup
brew "awscli"          # the r2-backup SOP (R2 speaks the S3 API)
brew "stripe/stripe-cli/stripe"
cask "gcloud-cli"
brew "uv"
