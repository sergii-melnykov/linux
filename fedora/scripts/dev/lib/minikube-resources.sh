#!/bin/bash
# Canonical Minikube sizing for the shared host cluster (all repos use this via cluster:ensure).

compute_minikube_resources() {
  local available_cpus total_mem_kb total_mem_gb

  available_cpus="$(nproc 2>/dev/null || echo 4)"
  total_mem_kb="$(grep MemTotal /proc/meminfo 2>/dev/null | awk '{print $2}' || echo 16777216)"
  total_mem_gb=$((total_mem_kb / 1024 / 1024))

  local reserved_cpus=6
  MINIKUBE_CPUS=$((available_cpus - reserved_cpus))
  if [[ $MINIKUBE_CPUS -gt 26 ]]; then MINIKUBE_CPUS=26; fi
  if [[ $MINIKUBE_CPUS -lt 2 ]]; then MINIKUBE_CPUS=2; fi

  local reserved_mem_gb=8
  local minikube_mem_gb=$((total_mem_gb - reserved_mem_gb))
  if [[ $minikube_mem_gb -lt 4 ]]; then minikube_mem_gb=4; fi
  MINIKUBE_MEM="${minikube_mem_gb}GB"

  export MINIKUBE_CPUS MINIKUBE_MEM
  info "Host: ${available_cpus} CPUs, ${total_mem_gb}GB RAM → Minikube: ${MINIKUBE_CPUS} CPUs, ${MINIKUBE_MEM}"
}