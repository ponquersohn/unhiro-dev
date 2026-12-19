.PHONY: release release-minor release-major

# Each source repository has its own version and release history.
# Example: make release REPO=backend
release:
	@./scripts/release.sh "$(REPO)" patch

release-minor:
	@./scripts/release.sh "$(REPO)" minor

release-major:
	@./scripts/release.sh "$(REPO)" major
