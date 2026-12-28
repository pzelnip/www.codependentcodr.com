#!/bin/sh
# Print a one-line description of a commit (default HEAD), escaped for use
# inside a JSON string in a Slack message.
#
# GitHub's merge commits have the subject "Merge pull request #N from ..." with
# the PR title in the body, so for those print "PR title (#N)" instead.
git log -1 --format='%s%n%b' "${1:-HEAD}" | awk '
    NR == 1 { subject = $0; next }
    NF && title == "" { title = $0 }
    END {
        if (subject ~ /^Merge pull request #[0-9]+ / && title != "") {
            split(subject, words, " ")
            subject = title " (" words[4] ")"
        }
        print subject
    }' | tr -d '\000-\037' | sed \
    -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' \
    -e 's/\\/\\\\/g' -e 's/"/\\"/g'
