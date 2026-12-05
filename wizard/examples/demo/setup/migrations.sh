# SPDX-License-Identifier: EUPL-1.2
# shellcheck shell=bash
#
# Rules for the .env of earlier versions of the project.

# 1.2: the loan period is counted in days.
wizard_renamed LOAN_PERIOD LOAN_DAYS

# 1.3: the old theme is gone.
wizard_retired LEGACY_SKIN
