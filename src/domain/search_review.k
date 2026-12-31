namespace search_review;

import std;

const REVIEW_PAGE_ROWS: i64 = 32;

fn can_apply(opened: bool, staged: bool, current: bool, complete: bool, writable: bool) -> bool
    ensures reviewed: !result || (opened && staged)
    ensures valid: !result || (current && complete && writable)
    ensures accept: !opened || !staged || !current || !complete || !writable || result
{
    return opened && staged && current && complete && writable;
}

fn page_end(first: i64, count: i64) -> i64
    requires valid: first >= 0 && first <= count
    ensures bounds: result >= first && result <= count
    ensures capacity: result - first <= REVIEW_PAGE_ROWS
    ensures full: count - first < REVIEW_PAGE_ROWS || result - first == REVIEW_PAGE_ROWS
    ensures last: count - first > REVIEW_PAGE_ROWS || result == count
{
    if count - first <= REVIEW_PAGE_ROWS { return count; }
    return first + REVIEW_PAGE_ROWS;
}

fn previous_page(first: i64) -> i64
    requires valid: first >= 0
    ensures start: first > REVIEW_PAGE_ROWS || result == 0
    ensures previous: first <= REVIEW_PAGE_ROWS || result == first - REVIEW_PAGE_ROWS
    ensures bounds: result >= 0 && result <= first
{
    if first <= REVIEW_PAGE_ROWS { return 0; }
    return first - REVIEW_PAGE_ROWS;
}
