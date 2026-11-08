#!/bin/bash

YAY_PACKAGES+=(
  visual-studio-code-bin
  sublime-text-4
  tableplus
  redisinsight-bin
)

PACMAN_PACKAGES+=(
  zed
  intellij-idea-community-edition
  go-task
)

VSCODE_EXTENSIONS+=(
  enkia.tokyo-night
  golang.go
  mhutchie.git-graph
  bradlc.vscode-tailwindcss
  oderwat.indent-rainbow
  aaron-bond.better-comments
  usernamehw.errorlens
  ms-python.python
  sumneko.lua
  biomejs.biome
  mechatroner.rainbow-csv
  vstirbu.vscode-mermaid-preview
)

if ! $WORK; then
  VSCODE_EXTENSIONS+=(
    ms-dotnettools.csdevkit
  )
fi
