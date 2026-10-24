# Deploys the AI Meeting Buddy MCP server to savage.local using the same
# Docker "SSH context" as server\deploy.ps1 - your local Docker CLI talks to
# the remote Docker daemon over SSH and streams the build context to it
# directly. Only the meeting-buddy-mcp service is touched; the receiver
# container is left alone.
#
# Prerequisites on savage.local:
#   - Docker (and the Compose plugin) installed and running
#   - your SSH key authorized for the account you connect as
#   - that account can run `docker` (in the "docker" group, or root)
#
# Prerequisites here:
#   - Docker Desktop / Docker CLI with the compose plugin
#   - `cp .env.example .env` and fill in MEETING_BUDDY_URL,
#     MEETING_BUDDY_READ_TOKEN, MCP_CONNECTOR_TOKEN and MCP_PUBLIC_HOST
#
# Usage:
#   .\deploy.ps1 setup              # one-time: register the remote context
#   .\deploy.ps1 deploy              # fast path: rebuild changed layers + (re)start
#   .\deploy.ps1 deploy --full       # full rebuild: --no-cache, then recreate container
#   .\deploy.ps1 logs                # tail the remote container's logs
#   .\deploy.ps1 restart             # restart the remote container
#   .\deploy.ps1 down                # stop and remove the remote container
#
# Override the host/user without editing this file:
#   $env:SAVAGE_HOST="savage.local"; $env:SAVAGE_USER="merlin"; .\deploy.ps1 deploy

param(
    [Parameter(Position = 0)]
    [string]$Command,

    [Parameter(Position = 1)]
    [string]$Flag
)

$ErrorActionPreference = "Stop"
Set-Location -Path $PSScriptRoot

$RemoteHost = if ($env:SAVAGE_HOST) { $env:SAVAGE_HOST } else { "savage.local" }
$RemoteUser = if ($env:SAVAGE_USER) { $env:SAVAGE_USER } else { "merlin" }
$ContextName = "savage-local"
$ComposeFile = "..\server\docker-compose.yml"
$Service = "meeting-buddy-mcp"

function Test-DockerContext($Name) {
    try {
        docker context inspect $Name 2>$null 1>$null
        return $LASTEXITCODE -eq 0
    }
    catch {
        return $false
    }
}

function Require-Context {
    if (-not (Test-DockerContext $ContextName)) {
        Write-Error "Docker context '$ContextName' doesn't exist yet - run '.\deploy.ps1 setup' first."
        exit 1
    }
}

switch ($Command) {
    "setup" {
        if (Test-DockerContext $ContextName) {
            Write-Host "Context '$ContextName' already exists (pointing at whatever host it was created with)."
            Write-Host "Remove it first with 'docker context rm $ContextName' if you need to change host/user."
        }
        else {
            docker context create $ContextName --docker "host=ssh://${RemoteUser}@${RemoteHost}"
            Write-Host "Created docker context '$ContextName' -> ssh://${RemoteUser}@${RemoteHost}"
        }
        Write-Host "Verifying it can reach the remote daemon..."
        try {
            docker --context $ContextName info 2>$null 1>$null
        }
        catch {}
        if ($LASTEXITCODE -eq 0) {
            Write-Host "OK - $RemoteHost is reachable and Docker is running there."
        }
        else {
            Write-Error "Could not reach the remote Docker daemon via '$ContextName'."
            exit 1
        }
    }

    "deploy" {
        Require-Context
        if (-not (Test-Path ".env")) {
            Write-Error "No .env found here - copy .env.example to .env and fill in MCP_CONNECTOR_TOKEN etc. first."
            exit 1
        }
        if ($Flag -eq "--full") {
            Write-Host "Full deploy: rebuilding all layers from scratch and recreating the container..."
            docker --context $ContextName compose -f $ComposeFile build --no-cache $Service
            docker --context $ContextName compose -f $ComposeFile up -d --no-deps --force-recreate $Service
        }
        else {
            docker --context $ContextName compose -f $ComposeFile up -d --no-deps --build $Service
        }
        Write-Host ""
        Write-Host "Deployed. MCP server is listening on ${RemoteHost}:8788 (/mcp, bearer auth)."
    }

    "logs" {
        Require-Context
        docker --context $ContextName compose -f $ComposeFile logs -f $Service
    }

    "down" {
        Require-Context
        docker --context $ContextName compose -f $ComposeFile rm -s -f $Service
    }

    "restart" {
        Require-Context
        docker --context $ContextName compose -f $ComposeFile restart $Service
    }

    default {
        Write-Host "Usage: .\deploy.ps1 {setup|deploy|logs|down|restart}"
        exit 1
    }
}
