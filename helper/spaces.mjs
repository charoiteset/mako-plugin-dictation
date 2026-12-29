// Which of Mako's spaces a chat is in, by the rules Mako's own window goes by, and where a new chat in a space starts.
const late = (a = {}, b = {}) => Number(a.wall_time ?? 0) - Number(b.wall_time ?? 0) || (a.logical ?? 0) - (b.logical ?? 0) || (a.node_id ?? "").localeCompare(b.node_id ?? "");
const there = (from, to) => Boolean(from) && (!to || late(from, to) > 0); // it was added, and not taken away since
const members = (set = {}) => Object.keys(set).filter((key) => there(set[key].added_at, set[key].removed_at));
const living = (set = {}) => Object.values(set).filter((x) => there(x.created_at, x.deleted_at)).sort((a, b) => (a.rank?.value ?? "").localeCompare(b.rank?.value ?? "") || a.id.localeCompare(b.id));
const within = (folder, path) => path === folder || Boolean(path?.startsWith(folder.replace(/\/?$/, "/")));
const same = (a, b) => a.toLowerCase() === b.toLowerCase();

export function spacesOf(state = {}, sessions = []) {
  const projects = living(state.projects).map((p) => {
    const roots = living(p.roots);
    return { id: p.id, noJoin: p.no_join?.value, remotes: roots.map((r) => r.remote?.value).filter(Boolean), owners: roots.map((r) => r.owner?.value).filter(Boolean), places: roots.flatMap((r) => members(r.locations)).map((key) => key.split("\0")) };
  });
  const spaces = living(state.spaces).map((s) => ({ id: s.id, name: s.name?.value ?? "", owners: members(s.owners), projects: members(s.projects), hidden: members(s.hidden), kept: members(s.sessions) }));
  const usual = spaces.find(({ id }) => id === state.default_space?.value) ?? spaces[0];

  function projectOf({ node_id: node, project: folder = "", repo, remote }) {
    const holding = projects.flatMap((p) => p.places.filter(([on, path]) => on === node && [folder, repo].some((x) => x && within(path, x))).map(([, path]) => ({ p, depth: path.length }))).sort((a, b) => b.depth - a.depth)[0];
    if (holding) return holding.p;
    const joined = remote ? projects.filter((p) => p.remotes.some((r) => same(r, remote))) : [];
    return joined.length === 1 && !joined[0].noJoin ? joined[0] : { id: remote ? `repo:${remote}` : `${node}\0${repo || folder}`, owners: [] };
  }
  function spaceOf(chat) {
    for (let s = chat, i = 0; s && i < 20; i++) { // a chat that was moved to a space takes along those it started
      const keeping = spaces.find(({ kept }) => kept.includes(`${s.node_id}\0${s.id}`));
      if (keeping) return keeping.name;
      s = s.parent_session_id && sessions.find(({ id }) => id === s.parent_session_id);
    }
    const project = projectOf(chat), owners = [...project.owners, chat.owner].filter(Boolean);
    return (spaces.find((s) => s.projects.includes(project.id)) ?? spaces.find((s) => !s.hidden.includes(project.id) && s.owners.some((o) => owners.some((x) => same(o, x)))) ?? usual)?.name ?? "";
  }
  // The folders of the projects that were put in a space, on one Mac.
  const foldersOf = (name, node) => (spaces.find((s) => s.name === name)?.projects ?? []).flatMap((id) => projects.find((p) => p.id === id)?.places ?? [id.split("\0")]).filter(([on, path]) => on === node && path).map(([, path]) => path);
  return { spaceOf, foldersOf };
}
