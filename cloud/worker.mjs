// Single-owner interval records. Backup credentials cannot change tracker data.
const json = (data, status = 200) => Response.json(data, {
  status, headers: {"Cache-Control": "no-store"}
})
const ms = 86400000
function estimate(rows) {
  if (!rows.length) return null
  const stamps = rows.map(r => Date.parse(r.day))
  const gaps = stamps.slice(1).map((v,i) => (stamps[i]-v)/ms).sort((a,b)=>a-b)
  const n = gaps.length
  const days = n ? Math.round((gaps[Math.floor(n/2)]+gaps[Math.floor((n-1)/2)])/2) : rows[0].initial_days
  return {last:rows[0].day, days, next:new Date(stamps[0]+days*ms).toISOString().slice(0,10), observed_intervals:n}
}
async function authorized(request, secret) {
  if (!secret || secret.length < 32) return false
  const bytes = new TextEncoder()
  const hash = s => crypto.subtle.digest("SHA-256",bytes.encode(s))
  const expected = new Uint8Array(await hash("Bearer "+secret))
  const actual = new Uint8Array(await hash(request.headers.get("Authorization") || ""))
  let diff = 0
  for (let i=0;i<expected.length;i++) diff |= expected[i]^actual[i]
  return diff===0
}
export default {
  async fetch(request, env) {
    const url = new URL(request.url)
    const backup = url.pathname === "/export"
    if (url.protocol !== "https:" || env.BACKUP_TOKEN === env.TRACKER_TOKEN ||
        !await authorized(request, backup ? env.BACKUP_TOKEN : env.TRACKER_TOKEN)) {
      return json({error:"Unauthorized"},401)
    }
    const db = env.DB.withSession("first-primary")
    if (backup) {
      const after = Number(url.searchParams.get("after") ?? 0)
      if (request.method!=="GET" || !Number.isSafeInteger(after) || after<0) return json({},400)
      const {results} = await db.prepare("SELECT * FROM completions WHERE seq>? ORDER BY seq LIMIT 200").bind(after).all()
      return json(results)
    }
    if (url.pathname!=="/interval" || request.method!=="POST") return json({},404)
    if (!/^application\/json(;|$)/i.test(request.headers.get("Content-Type") || "")) return json({},415)
    const reader=request.body?.getReader()
    if (!reader) return json({},400)
    const buf=new Uint8Array(1024)
    let used=0
    while (true) {
      const {done,value}=await reader.read()
      if (done) break
      if (used+value.length>buf.length) { await reader.cancel(); return json({},413) }
      buf.set(value,used)
      used+=value.length
    }
    let input
    try { input=JSON.parse(new TextDecoder().decode(buf.subarray(0,used))) }
    catch { return json({},400) }
    const {tracker,day,initial_days:initial}=input || {}
    if (typeof tracker!=="string" || !/^[a-z][a-z0-9-]{0,63}$/.test(tracker)) return json({},400)
    if (day!==undefined) {
      const today=new Intl.DateTimeFormat("sv-SE",{timeZone:env.TIMEZONE || "UTC"}).format(new Date())
      if (typeof day!=="string" || !/^\d{4}-\d\d-\d\d$/.test(day) || day>today ||
          !Number.isFinite(Date.parse(day)) || new Date(day).toISOString().slice(0,10)!==day ||
          !Number.isInteger(initial) || initial<1 || initial>3660) return json({},400)
      await db.prepare("INSERT INTO completions(tracker,day,initial_days) VALUES (?,?,?) ON CONFLICT(tracker,day) DO NOTHING")
        .bind(tracker,day,initial).run()
    }
    const {results}=await db.prepare("SELECT day,initial_days FROM completions WHERE tracker=? ORDER BY day DESC LIMIT 6").bind(tracker).all()
    return json({tracker,...(estimate(results) || {last:null})})
  }
}
