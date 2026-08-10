SHELL := /bin/bash

PHP_VERSION ?= 8.5
IMAGE ?= laravel-docker-base:local-$(PHP_VERSION)

.DEFAULT_GOAL := help

.PHONY: help build lint test test-all

help:
	@printf '%s\n' \
		'make build PHP_VERSION=8.5  Build one runtime image' \
		'make lint                   Run shell and Dockerfile checks' \
		'make test PHP_VERSION=8.5   Build and smoke one PHP version' \
		'make test-all               Build and smoke PHP 8.3, 8.4 and 8.5'

build:
	docker build --build-arg PHP_VERSION=$(PHP_VERSION) --tag $(IMAGE) .

lint:
	./tests/static.sh

test:
	./tests/smoke.sh $(PHP_VERSION)

test-all:
	@for version in 8.3 8.4 8.5; do ./tests/smoke.sh "$$version"; done
