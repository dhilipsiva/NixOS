set positional-arguments
set shell := ["bash", "-euo", "pipefail", "-c"]

default:
    @just --list

# The repository's wrapper selects its pinned nixosctl package.
check *args:
    @scripts/nixosctl check "$@"

status:
    @scripts/nixosctl status

# Use the original command and its deployment safeguards.
task +args:
    @scripts/nixosctl "$@"

shell:
    nix develop
