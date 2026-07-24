SHELL := /bin/bash

PROXMOX_ENV := inventory/proxmox.env


.PHONY: help list inventory hosts ping run check

help:
	@echo "Commandes Ansible disponibles :"
	@echo "  make list                         # Affiche l'inventaire en arbre"
	@echo "  make inventory                    # Affiche l'inventaire complet JSON"
	@echo "  make hosts GROUP=tag_k8s          # Liste les machines d'un groupe"
	@echo "  make ping                         # Ping toutes les machines Kubernetes"
	@echo "  make ping TAG=tag_k8s_worker      # Ping seulement un tag/groupe"
	@echo "  make run                          # Lance le playbook global"
	@echo "  make run TAG=tag_k8s_worker       # Lance le playbook limité à un tag/groupe"
	@echo "  make run TAG=tag_k8s_master       # Lance le playbook limité au master"
	@echo "  make check                        # Dry-run global"
	@echo "  make check TAG=tag_k8s_worker     # Dry-run limité à un tag/groupe"


list:
	@source $(PROXMOX_ENV) && ansible-inventory --graph


inventory:
	@source $(PROXMOX_ENV) && ansible-inventory --list


hosts:
	@test -n "$(GROUP)" || \
		(echo "Utilisation: make hosts GROUP=tag_k8s" && exit 1)
	@source $(PROXMOX_ENV) && ansible $(GROUP) --list-hosts


ping:
	@if [ -n "$(TAG)" ]; then \
		source $(PROXMOX_ENV) && ansible $(TAG) -m ping; \
	else \
		source $(PROXMOX_ENV) && ansible tag_k8s -m ping; \
	fi


run:
	@if [ -n "$(TAG)" ]; then \
		source $(PROXMOX_ENV) && ansible-playbook site.yml --limit $(TAG); \
	else \
		source $(PROXMOX_ENV) && ansible-playbook site.yml; \
	fi


check:
	@if [ -n "$(TAG)" ]; then \
		source $(PROXMOX_ENV) && ansible-playbook site.yml --check --limit $(TAG); \
	else \
		source $(PROXMOX_ENV) && ansible-playbook site.yml --check; \
	fi