#!/bin/bash

MISE_PACKAGES+=(
  node@lts
  pnpm@latest
)

PNPM_PACKAGES+=(
  @biomejs/biome@latest
  @anthropic-ai/claude-code@latest
  @opencode/cli@latest
)
