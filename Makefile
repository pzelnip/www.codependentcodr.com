PY?=python3
# Use the uv-managed environment when uv is installed (local dev); fall back to
# whatever pelican is on the PATH otherwise (e.g. the Docker build image)
ifneq ($(shell command -v uv),)
PELICAN?=uv run pelican
else
PELICAN?=pelican
endif
PELICANOPTS=

BASEDIR=$(CURDIR)
INPUTDIR=$(BASEDIR)/content
OUTPUTDIR=$(BASEDIR)/output
CONFFILE=$(BASEDIR)/pelicanconf.py
PUBLISHCONF=$(BASEDIR)/publishconf.py

SITE_NAME=codependentcodr
USER_NAME=pzelnip
REPO_NAME=$(USER_NAME)/www.codependentcodr.com

SHA := $(shell git rev-parse --short HEAD)
DEPLOY_TIME := $(shell date -u +"%Y-%m-%dT%H-%M-%SZ_%s")
HOST := $(shell hostname)

# Slack user ID to @-mention when a deploy fails, taken from the environment
# (set as the SLACK_FAILURE_USER repository variable in GitHub); no mention if unset
ifdef SLACK_FAILURE_USER
SLACK_MENTION := <@$(SLACK_FAILURE_USER)>
endif

# Link to the GitHub Actions run, if we're running inside one (GitHub sets
# these env vars on every run); empty when deploying from elsewhere
ifdef GITHUB_RUN_ID
RUN_LINK := \n<$(GITHUB_SERVER_URL)/$(GITHUB_REPOSITORY)/actions/runs/$(GITHUB_RUN_ID)|GitHub Actions run>
endif

# Fail on HTTP errors (so a rejected post fails the step) and don't hang
# forever if Slack stops responding
SLACK_CURL := curl --fail --silent --show-error --connect-timeout 10 --max-time 30

RELATIVE ?= 0
ifeq ($(RELATIVE), 1)
	PELICANOPTS += --relative-urls
endif

html:
	$(PELICAN) $(INPUTDIR) -o $(OUTPUTDIR) -s $(CONFFILE) $(PELICANOPTS)
	if test -d $(BASEDIR)/extra; then cp $(BASEDIR)/extra/* $(OUTPUTDIR)/; fi

clean:
	[ ! -d $(OUTPUTDIR) ] || rm -rf $(OUTPUTDIR)
	docker images | grep $(SITE_NAME) | awk {'print $3'} | xargs docker rmi

regenerate:
	$(PELICAN) $(INPUTDIR) -o $(OUTPUTDIR) -s $(CONFFILE) $(PELICANOPTS)
	if test -d $(BASEDIR)/extra; then cp $(BASEDIR)/extra/* $(OUTPUTDIR)/; fi

publish:
	$(PELICAN) $(INPUTDIR) -o $(OUTPUTDIR) -s $(PUBLISHCONF) $(PELICANOPTS)
	if test -d $(BASEDIR)/extra; then cp $(BASEDIR)/extra/* $(OUTPUTDIR)/; fi

devserver: regenerate
	$(PELICAN) --listen

cleanbranches:
	git remote | xargs -n 1 git fetch -v --prune $1
	git branch --merged | egrep -v "^\*|^[[:space:]]*(main|dev)$$" | xargs git branch -d

tag:
	echo "tagging: $(DEPLOY_TIME)_$(SHA)"
	git tag "$(DEPLOY_TIME)_$(SHA)"
	git push https://${GH_TOKEN}@github.com/$(REPO_NAME) $(DEPLOY_TIME)_$(SHA)

dockerbuild:
	echo "$$DOCKER_PASSWORD" | docker login -u "$$DOCKER_USERNAME" --password-stdin
	docker build -t $(SITE_NAME):latest .

dockerrun: dockerbuild
	docker run -it --rm $(SITE_NAME):latest /bin/sh

dockerpush:
	echo "$(DOCKER_PASSWORD)" | docker login -u "$(DOCKER_USERNAME)" --password-stdin
	docker tag $(SITE_NAME) $(USER_NAME)/$(SITE_NAME):latest
	docker tag $(SITE_NAME) $(USER_NAME)/$(SITE_NAME):$(SHA)
	docker push $(USER_NAME)/$(SITE_NAME):latest
	docker push $(USER_NAME)/$(SITE_NAME):$(SHA)

# The headline is expanded by the shell, not make, so that nothing in a commit
# message can be run as a command
slackpost:
	$(SLACK_CURL) -X POST --data-urlencode "payload={\"channel\": \"#$(SITE_NAME)\", \"username\": \"$(USER)@$(HOST)\", \"text\": \":white_check_mark: Deployed $(SITE_NAME), $(SHA).  https://www.$(SITE_NAME).com\n$$(./deploy_headline.sh)$(RUN_LINK)\", \"icon_emoji\": \":rocket:\"}" https://hooks.slack.com/services/$(SLACK_TOKEN)

slackpost-failure:
	$(SLACK_CURL) -X POST --data-urlencode "payload={\"channel\": \"#$(SITE_NAME)\", \"username\": \"$(USER)@$(HOST)\", \"text\": \":x: $(SLACK_MENTION) Deploy of $(SITE_NAME), $(SHA) FAILED.$(RUN_LINK)\", \"icon_emoji\": \":rotating_light:\"}" https://hooks.slack.com/services/$(SLACK_TOKEN)

cfinvalidate:
	aws cloudfront create-invalidation --distribution-id ER3YIY14W87BX --paths '/*.html' '/' '/feeds/all.atom.xml'

s3_upload:
	docker run -e AWS_ACCESS_KEY_ID=$(AWS_ACCESS_KEY_ID) -e AWS_SECRET_ACCESS_KEY=$(AWS_SECRET_ACCESS_KEY) --rm -it -w /build $(SITE_NAME):latest ./s3_push.sh

# Everything but the Slack post, so CI can tell a failed deploy apart from a
# failed notification
deploy-site: dockerbuild s3_upload tag dockerpush

deploy: deploy-site slackpost

# Upgrade everything in uv.lock to the newest versions pyproject.toml allows,
# then install the result
update-dependencies:
	uv lock --upgrade
	uv sync

.PHONY: html clean regenerate devserver stopserver publish s3_upload cleanbranches tag dockerbuild dockerrun dockerpush slackpost slackpost-failure cfinvalidate deploy-site deploy update-dependencies
