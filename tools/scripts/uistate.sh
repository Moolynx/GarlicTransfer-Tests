#!/bin/bash
# uistate.sh: what the Macs of the newest run of the tap tests are doing
R=repos/Moolynx/GarlicTransfer-Tests; I=$(gh api "$R/actions/runs?branch=temp-ui-check&per_page=1" --jq '.workflow_runs[0].id')
gh api $R/actions/runs/$I/jobs --jq '.jobs[]|select(.name!="clean")|[.id,.name,.status,(.conclusion//""),([.steps[]|select(.status=="in_progress")|.name]|join(","))]|@tsv'; date -u +%T
