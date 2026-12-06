# Settings every justfile shares. A module reads no setting from the justfile that loads it, so
# each one imports this file.

set shell := ["bash", "-euo", "pipefail", "-c"]
set script-interpreter := ["bash", "-euo", "pipefail"]
set positional-arguments

# README.md and CLAUDE.md are notes for people and agents that no test or build reads. Every
# gate scoped with --path adds these exclusions, so editing a note never reruns a test. A gate
# whose tool checks Markdown, such as prettier, leaves them out.
notes_exclusion_paths := "--path ':(exclude,glob,icase)**/readme.md' --path ':(exclude,glob,icase)**/claude.md'"
