#!/bin/bash
# Usage: ./run_tests.sh before   |  ./run_tests.sh after   (runs against local DB on port 5433 via docker)
# Then: ./run_tests.sh compare   (diff before vs after; only T1 and the reads_full/reads_old table should differ)
cd "$(dirname "$0")"
case "$1" in
  before|after)
    mkdir -p "$1"
    docker exec -i candidate-screening-poc-db-1 psql -U postgres -d client_analytics_db -X < mv_repoint_tests.sql > "$1/$1_results.txt" 2>&1
    echo "saved $1/$1_results.txt";;
  compare)
    diff before/before_results.txt after/after_results.txt && echo "IDENTICAL";;
  *) echo "usage: $0 before|after|compare";;
esac
