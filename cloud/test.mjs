import assert from "node:assert/strict"
import {DatabaseSync} from "node:sqlite"
import {readFileSync} from "node:fs"
import worker from "./worker.mjs"
const db = new DatabaseSync(":memory:")
db.exec(readFileSync(new URL("./schema.sql",import.meta.url),"utf8"))
const env = {DB:{withSession:()=>({prepare:sql=>({bind:(...v)=>({
  run:()=>db.prepare(sql).run(...v),all:()=>({results:db.prepare(sql).all(...v)})
})})})},TRACKER_TOKEN:"a".repeat(40),BACKUP_TOKEN:"b".repeat(40)}
async function call(data,token=env.TRACKER_TOKEN,status=200,path="/interval") {
  const response=await worker.fetch(new Request("https://example.org"+path,{
    method:data?"POST":"GET",headers:{"Authorization":"Bearer "+token,"Content-Type":"application/json"},
    body:JSON.stringify(data)
  }),env)
  assert.equal(response.status,status)
  return response.json()
}
const input={tracker:"filter",day:"2025-01-01",initial_days:10}
await call(input,env.BACKUP_TOKEN,401)
await call(undefined,env.TRACKER_TOKEN,401,"/export")
await call({...input,day:"2025-02-30"},undefined,400)
await call({...input,tracker:"x".repeat(2048)},undefined,413)
assert.equal((await call(input)).next,"2025-01-11")
await call(input)
assert.equal((await call({...input,day:"2025-01-14"})).next,"2025-01-27")
assert.equal((await call({tracker:"filter"})).observed_intervals,1)
assert.equal((await call(undefined,env.BACKUP_TOKEN,200,"/export")).length,2)
assert.equal((await call(undefined,env.BACKUP_TOKEN,200,"/export?after=1")).length,1)
console.log("Access separation, validation, deduplication, predictions and incremental export passed")
