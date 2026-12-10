///|
/// Parses one repository security advisory from the REST API, as served by
/// `GET /repos/{owner}/{repo}/security-advisories/{ghsa_id}`. Only a
/// published advisory that credits `login` is accepted: anything else means
/// the configured list is wrong, so it fails and the run warns about it.
pub fn parse_repository_advisory(
  data : Json,
  owner~ : String,
  repo~ : String,
  login~ : String,
) -> Advisory raise {
  guard data
    is {
      "ghsa_id": String(ghsa_id),
      "summary": String(summary),
      "state": String(state),
      "html_url": String(url),
      "published_at": published_at,
      "credits": Array(credits),
      ..
    } else {
    fail("unexpected security advisory response: \{data.stringify()}")
  }
  guard state == "published" && published_at is String(published_at) else {
    fail("\{ghsa_id} is not published (state: \{state})")
  }
  guard credits
    .iter()
    .any(credit => credit is { "login": String(l), .. } && l == login) else {
    fail("\{ghsa_id} does not credit \{login}")
  }
  guard parse_iso8601_utc(published_at) is Some(unix) else {
    fail("unexpected security advisory timestamp: \{published_at}")
  }
  let severity = match data {
    { "severity": String(severity), .. } => severity
    _ => ""
  }
  { owner, repo, ghsa_id, summary, severity, url, date: jst_date(unix), }
}

///|
/// Newest first; advisories published on the same day keep a stable order by ID.
pub fn sort_advisories(advisories : Array[Advisory]) -> Array[Advisory] {
  advisories.sort_by((a, b) => {
    if a.date != b.date {
      b.date.compare(a.date)
    } else {
      a.ghsa_id.compare(b.ghsa_id)
    }
  })
  advisories
}
