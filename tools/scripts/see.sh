#!/bin/bash
# see.sh [MINUTES]: wait until the finger tests move on, then show notes
R=repos/Moolynx/GarlicTransfer-Tests
RUN=$(gh api "$R/actions/runs?per_page=1&branch=temp-ui-check" --jq '.workflow_runs[0].id')
gh api $R/actions/runs/$RUN/jobs --jq '.jobs[]|[.name,.status,(.conclusion//""),.started_at,(.completed_at//"")]|@tsv'
