#! /usr/bin/env bash

# Create a root .env for CI from the committed .env.example.
# The real .env is not tracked by Git, so CI generates throwaway secrets for
# the ephemeral test database instead of reusing any real value.

set -e
set -x

if [[ -f .env ]]; then
  echo ".env already exists, leaving it untouched"
  exit 0
fi

random_secret() {
  openssl rand -hex 32
}

sed \
  -e "s|^SECRET_KEY=.*|SECRET_KEY=$(random_secret)|" \
  -e "s|^FIRST_SUPERUSER_PASSWORD=.*|FIRST_SUPERUSER_PASSWORD=$(random_secret)|" \
  -e "s|^POSTGRES_PASSWORD=.*|POSTGRES_PASSWORD=$(random_secret)|" \
  .env.example > .env

chmod 600 .env

echo "Created .env with generated secrets"
