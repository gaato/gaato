///|
let activity_start : String = "<!-- activity:start -->"

///|
let activity_end : String = "<!-- activity:end -->"

///|
fn markdown_text(value : String) -> String {
  let sb = StringBuilder()
  for c in value {
    match c {
      '\\' | '`' | '*' | '_' | '~' | '[' | ']' | '!' | '|' | '<' | '>' => {
        sb.write_char('\\')
        sb.write_char(c)
      }
      '\n' | '\r' | '\t' => sb.write_char(' ')
      _ => sb.write_char(c)
    }
  }
  sb.to_string()
}

///|
fn markdown_url(value : String) -> String {
  let sb = StringBuilder()
  for c in value {
    match c {
      '(' | ')' | '\\' => {
        sb.write_char('\\')
        sb.write_char(c)
      }
      ' ' => sb.write_string("%20")
      '<' => sb.write_string("%3C")
      '>' => sb.write_string("%3E")
      '\n' | '\r' | '\t' => ()
      _ => sb.write_char(c)
    }
  }
  sb.to_string()
}

///|
fn markdown_link(label : String, url : String) -> String {
  "[\{markdown_text(label)}](\{markdown_url(url)})"
}

///|
/// Escapes text for HTML element content and double-quoted attribute values.
/// Markdown is not parsed inside an HTML block, so this, not `markdown_text`,
/// applies there.
fn html_text(value : String) -> String {
  let sb = StringBuilder()
  for c in value {
    match c {
      '&' => sb.write_string("&amp;")
      '<' => sb.write_string("&lt;")
      '>' => sb.write_string("&gt;")
      '"' => sb.write_string("&quot;")
      '\n' | '\r' | '\t' => sb.write_char(' ')
      _ => sb.write_char(c)
    }
  }
  sb.to_string()
}

///|
fn github_link(label : String, path : String) -> String {
  markdown_link(label, "https://github.com/\{path}")
}

///|
/// Pull request state, in GitHub's own colours: purple for merged, green for
/// open. Rendering them at the start of the line keeps the markers in one
/// column, so the mix is readable at a glance.
let merged_marker : String = "\u{1F7E3}"

///|
let open_marker : String = "\u{1F7E2}"

///|
fn short_name(name : String, login~ : String) -> String {
  match name.strip_prefix("\{login}/") {
    Some(rest) => rest.to_owned()
    None => name
  }
}

///|
/// The upstream PRs sent to one project, newest first. Grouping them keeps a
/// project that takes many PRs to one heading instead of repeating its name on
/// every line.
priv struct UpstreamProject {
  name : String
  /// The project's page on its forge, or none when the PR URL has a shape
  /// this renderer does not know.
  url : String?
  prs : Array[UpstreamPullRequest]
}

///|
/// Splits a forge reference at its last `#`, `!` or `~` into the project
/// (`owner/repo`) and the marked number (`#1`), as every forge writes it in
/// `UpstreamPullRequest::reference`. A reference without a marker is kept
/// whole on both sides.
fn split_reference(reference : String) -> (String, String) {
  let mut at = -1
  for marker in ["#", "!", "~"] {
    if reference.rev_find(marker) is Some(i) && i > at {
      at = i
    }
  }
  if at <= 0 {
    (reference, reference)
  } else {
    (reference[:at].to_owned(), reference[at:].to_owned())
  }
}

///|
/// The project page for a PR URL: the repository on GitHub and GitLab, and the
/// project's changes on Gerrit, which has no repository page of its own.
fn project_url(url : String, project : String) -> String? {
  if url.rev_find("/pull/") is Some(i) {
    Some(url[:i].to_owned())
  } else if url.rev_find("/-/merge_requests/") is Some(i) {
    Some(url[:i].to_owned())
  } else if url.contains("/+/") && url.find("/c/") is Some(i) {
    Some("\{url[:i]}/q/project:\{project}")
  } else {
    None
  }
}

///|
/// Groups upstream PRs by project, keeping their order: projects appear in
/// the order of their newest PR when `prs` is newest first. The key includes
/// the project URL, so the same path on two forges stays two projects.
fn group_upstream(prs : Array[UpstreamPullRequest]) -> Array[UpstreamProject] {
  let index : Map[String, Int32] = Map([])
  let projects : Array[UpstreamProject] = []
  for pr in prs {
    let (name, _) = split_reference(pr.reference)
    let url = project_url(pr.url, name)
    let key = match url {
      Some(url) => url
      None => name
    }
    match index.get(key) {
      Some(i) => projects[i].prs.push(pr)
      None => {
        index.set(key, projects.length())
        projects.push({ name, url, prs: [pr], })
      }
    }
  }
  projects
}

///|
/// A project heading followed by one nested line per PR. Only the newest
/// `per_project` PRs get a line, so a project that takes many PRs does not
/// crowd out the rest; its older ones fold into a last line.
fn render_upstream_projects(
  sb : StringBuilder,
  projects : ArrayView[UpstreamProject],
  per_project~ : Int32,
) -> Unit {
  for project in projects {
    let heading = match project.url {
      Some(url) => markdown_link(project.name, url)
      None => markdown_text(project.name)
    }
    sb <+ "- \{heading}\n"
    let shown = project.prs.length().min(per_project)
    for pr in project.prs[:shown] {
      let state = if pr.merged { merged_marker } else { open_marker }
      let (_, number) = split_reference(pr.reference)
      sb <+
        "  - \{state} \{markdown_text(pr.date)} · \{markdown_link(number, pr.url)} — \{markdown_text(pr.title)}\n"
    }
    let rest = project.prs[shown:]
    if rest.length() > 0 {
      // Written as HTML on one line: Markdown inside the block would need
      // blank lines, which make the list loose and space this project's lines
      // apart from every other project's.
      sb <+ "  - <details><summary>\{rest.length()} more</summary><ul>"
      for pr in rest {
        let state = if pr.merged { merged_marker } else { open_marker }
        let (_, number) = split_reference(pr.reference)
        sb <+
          "<li>\{state} \{html_text(pr.date)} · <a href=\"\{html_text(pr.url)}\">\{html_text(number)}</a> — \{html_text(pr.title)}</li>"
      }
      sb <+ "</ul></details>\n"
    }
  }
}

///|
/// The submit requests for one package, oldest first: the order an update
/// moves through a devel project into openSUSE:Factory.
priv struct PackageSubmissions {
  pkg : String
  requests : Array[SubmitRequest]
}

///|
/// Groups submit requests by package, most recently submitted package first.
fn group_by_package(
  requests : Array[SubmitRequest],
) -> Array[PackageSubmissions] {
  let by_package : Map[String, Array[SubmitRequest]] = Map([])
  for request in requests {
    match by_package.get(request.pkg) {
      Some(list) => list.push(request)
      None => by_package.set(request.pkg, [request])
    }
  }
  let groups : Array[PackageSubmissions] = []
  for pkg, list in by_package {
    list.sort_by((a, b) => {
      if a.date != b.date {
        a.date.compare(b.date)
      } else {
        a.number - b.number
      }
    })
    groups.push({ pkg, requests: list, })
  }
  groups.sort_by((a, b) => {
    let a_date = a.requests[a.requests.length() - 1].date
    let b_date = b.requests[b.requests.length() - 1].date
    if a_date != b_date {
      b_date.compare(a_date)
    } else {
      a.pkg.compare(b.pkg)
    }
  })
  groups
}

///|
/// Splits a package's requests, oldest first, into update rounds. An update
/// moves through each project at most once, so a request to a project the
/// current round already reached starts the next round.
fn split_rounds(requests : Array[SubmitRequest]) -> Array[Array[SubmitRequest]] {
  let rounds : Array[Array[SubmitRequest]] = []
  let mut round : Array[SubmitRequest] = []
  for request in requests {
    if round.iter().any(r => r.project == request.project) {
      rounds.push(round)
      round = []
    }
    round.push(request)
  }
  if round.length() > 0 {
    rounds.push(round)
  }
  rounds
}

///|
/// One package's line: its latest state and date, then the path of its latest
/// update round. Earlier rounds are only counted, so the line keeps its length
/// however often the package is updated; the package page links their history.
fn render_package(sb : StringBuilder, group : PackageSubmissions) -> Unit {
  let latest = group.requests[group.requests.length() - 1]
  let state = if latest.accepted { merged_marker } else { open_marker }
  let package_url = "\{obs_web_url}/package/show/\{latest.project}/\{group.pkg}"
  sb <+
    "- \{state} \{markdown_text(latest.date)} · \{markdown_link(group.pkg, package_url)} —"
  let rounds = split_rounds(group.requests)
  for i, request in rounds[rounds.length() - 1] {
    if i > 0 {
      sb <+ " →"
    }
    sb <+
      " \{markdown_text(request.project)} \{markdown_link("#\{request.number}", request.url)}"
  }
  if rounds.length() > 1 {
    sb <+ " (+\{rounds.length() - 1} earlier)"
  }
  sb <+ "\n"
}

///|
/// Renders the recent activity section as Markdown for the profile README.
/// Upstream PRs are grouped by project: `prs_per_project` caps the lines each
/// project shows and `max_projects` the projects listed, and what is past
/// either cap stays reachable in a collapsed block. `max_packages` caps the
/// package list, and the rest is summarised in one trailing line. Either way
/// the saved JSON can hold more than the README shows.
pub fn render_markdown(
  activity : Activity,
  login~ : String,
  max_projects~ : Int32 = 20,
  prs_per_project~ : Int32 = 2,
  max_packages~ : Int32 = 10,
) -> String {
  let sb = StringBuilder()
  sb <+ "## Recent activity\n\n"
  sb <+ "### Upstream\n\n"
  sb <+
    "PRs, merge requests and Gerrit changes created in the last \{activity.upstream_days} days, currently \{merged_marker} merged or \{open_marker} open.\n\n"
  if activity.upstream.length() == 0 {
    sb <+ "- Nothing yet.\n"
  }
  let projects = group_upstream(activity.upstream)
  let split = projects.length().min(max_projects)
  render_upstream_projects(sb, projects[:split], per_project=prs_per_project)
  let hidden = projects.length() - split
  if hidden > 0 {
    // Blank lines around the list make GitHub parse it as Markdown inside the
    // HTML block, so the usual escaping still applies to it.
    let unit = if hidden == 1 { "project" } else { "projects" }
    sb <+ "\n<details><summary>…and \{hidden} more \{unit}</summary>\n\n"
    render_upstream_projects(sb, projects[split:], per_project=prs_per_project)
    sb <+ "\n</details>\n"
  }
  // Only listed advisories are fetched, so an empty list means none are
  // configured yet and the heading would say nothing.
  if activity.advisories.length() > 0 {
    sb <+ "\n### Security\n\n"
    sb <+
      "Vulnerabilities I found in upstream projects, published as GitHub security advisories.\n\n"
    for advisory in activity.advisories {
      let label = "\{advisory.owner}/\{advisory.repo} \{advisory.ghsa_id}"
      sb <+
        "- \{markdown_text(advisory.date)} · \{markdown_link(label, advisory.url)} — \{markdown_text(advisory.summary)}"
      if advisory.severity != "" {
        sb <+ " (\{markdown_text(advisory.severity)})"
      }
      sb <+ "\n"
    }
  }
  sb <+ "\n### Packaging\n\n"
  sb <+
    "openSUSE packages submitted through [OBS](\{obs_web_url}) in the last \{activity.upstream_days} days, currently \{merged_marker} accepted or \{open_marker} in review.\n\n"
  let packages = group_by_package(activity.packaging)
  if packages.length() == 0 {
    sb <+ "- Nothing yet.\n"
  }
  for group in packages[:packages.length().min(max_packages)] {
    render_package(sb, group)
  }
  if packages.length() > max_packages {
    sb <+ "- …and \{packages.length() - max_packages} more\n"
  }
  sb <+ "\n### Working on\n\n"
  sb <+ "Commits, last \{activity.repo_days} days.\n\n"
  // One run of `name count` pairs: the description above already says the
  // counts are commits, and a line per repository made the section the
  // longest on the page for the least information.
  if activity.repos.length() == 0 {
    sb <+ "Nothing yet.\n"
  }
  for i, repo in activity.repos {
    if i > 0 {
      sb <+ " · "
    }
    sb <+
      "\{github_link(short_name(repo.name, login~), repo.name)} \{repo.commits}"
  }
  if activity.repos.length() > 0 {
    sb <+ "\n"
  }
  sb <+ "\n### Writing\n\n"
  if activity.posts.length() == 0 {
    sb <+ "- Nothing yet.\n"
  }
  for post in activity.posts {
    sb <+
      "- \{markdown_text(post.date)} · \{markdown_link(post.title, post.url)}"
    if post.source != "" {
      sb <+ " (\{markdown_text(post.source)})"
    }
    sb <+ "\n"
  }
  // `<sub>` is inline HTML inside a paragraph, so Markdown escaping still
  // applies to its content.
  sb <+ "\n<sub>Updated \{markdown_text(activity.generated_on)}</sub>\n"
  sb.to_string()
}

///|
/// Replaces exactly one marked activity section, preserving the rest of README.
pub fn update_readme(
  readme : String,
  activity : Activity,
  login~ : String,
  max_projects~ : Int32 = 20,
  prs_per_project~ : Int32 = 2,
  max_packages~ : Int32 = 10,
) -> String raise {
  guard readme.find(activity_start) is Some(start) else {
    fail("README activity start marker is missing")
  }
  let content_start = start + activity_start.length()
  guard readme[content_start:].find(activity_end) is Some(relative_end) else {
    fail("README activity end marker is missing")
  }
  let end = content_start + relative_end
  guard readme[:start].find(activity_end) is None &&
    readme[content_start:end].find(activity_start) is None &&
    readme[end + activity_end.length():].find(activity_start) is None &&
    readme[end + activity_end.length():].find(activity_end) is None else {
    fail("README activity markers are duplicated or out of order")
  }
  readme[:content_start].to_owned() +
  "\n\n" +
  render_markdown(
    activity,
    login~,
    max_projects~,
    prs_per_project~,
    max_packages~,
  ) +
  "\n" +
  readme[end:].to_owned()
}
