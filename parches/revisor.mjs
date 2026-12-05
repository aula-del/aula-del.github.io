// Añade el modo «revisor» (solo lectura) a la web ya compilada. Uso: node parches/revisor.mjs <carpeta-del-sitio>
// Cada cambio exige que su texto de anclaje aparezca exactamente una vez; si no, se detiene sin escribir nada.
// Ver parches/LEEME.md.
import fs from "node:fs";
import path from "node:path";

const site = path.resolve(process.argv[2] || "_site");
const chunks = path.join(site, "_next/static/chunks");
const findChunk = (needle) => {
  const hits = fs.readdirSync(chunks).filter((f) => f.endsWith(".js") && fs.readFileSync(path.join(chunks, f), "utf8").includes(needle));
  if (hits.length !== 1) throw new Error(`«${needle}» está en ${hits.length} archivos`);
  return path.join(chunks, hits[0]);
};
const patch = (file, edits) => {
  let src = fs.readFileSync(file, "utf8");
  if (src.includes("__del_revisor")) return console.log("ya parcheado:", path.basename(file));
  for (const [from, to] of edits) {
    const n = src.split(from).length - 1;
    if (n !== 1) throw new Error(`${path.basename(file)}: el anclaje aparece ${n} veces: ${from.slice(0, 80)}`);
    src = src.replace(from, () => to);
  }
  fs.writeFileSync(file, src + "\n/*__del_revisor*/");
  console.log("parcheado:", path.basename(file), edits.length, "cambios");
};

// ---------- Panel del profesor (/profesor/) ----------
const REVBOX = `function __RevBox(){let[x,X]=(0,s.useState)(null),[t,T]=(0,s.useState)(""),[m,M]=(0,s.useState)(""),L=(0,s.useCallback)(async()=>{let{data:d,error:er}=await (0,r.f)().from("revisores").select("email").order("email");er?(X(null),M("falta")):(X(d||[]),M(""))},[]);(0,s.useEffect)(()=>{L()},[L]);let em=[...new Set(t.split(/[\\s,;]+/).map(v=>v.trim().toLowerCase()).filter(v=>/^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$/.test(v)))],add=async()=>{let{error:er}=await (0,r.f)().rpc("anadir_revisores",{p_emails:em});er?M("No se han podido añadir: "+er.message):(T(""),M("Añadidos. Ya pueden entrar en esta misma página con su correo."),L())},del=async v=>{let{error:er}=await (0,r.f)().rpc("quitar_revisor",{p_email:v});er?M("No se ha podido quitar: "+er.message):L()};return(0,a.jsxs)(a.Fragment,{children:[(0,a.jsx)("h2",{className:"h3",children:["Revisores · profesorado de la EUDI (",x?x.length:0,")"]}),(0,a.jsx)("p",{className:"hint",children:"Pueden entrar en este panel con su correo y ver los grupos, su avance, el trabajo y las entregas, en modo solo lectura. No ven correos del alumnado, códigos de grupo, coevaluación, SABI ni esta lista."}),"falta"===m?(0,a.jsxs)("p",{className:"hint",children:["Falta activar los revisores en la base de datos: ejecuta una vez ",(0,a.jsx)("code",{children:"revisores.sql"})," en Supabase → SQL Editor. No borra nada."]}):(0,a.jsxs)(a.Fragment,{children:[(0,a.jsxs)("div",{className:"field",children:[(0,a.jsx)("label",{htmlFor:"rev-paste",children:"Correos de revisores para añadir"}),(0,a.jsx)("textarea",{id:"rev-paste",rows:2,value:t,onChange:e=>T(e.target.value)})]}),(0,a.jsx)("div",{className:"actions-row",children:(0,a.jsxs)("button",{type:"button",className:"btn",disabled:!em.length,onClick:()=>void add(),children:["Añadir ",em.length," ",1===em.length?"revisor":"revisores"]})}),m?(0,a.jsx)("p",{className:"hint",role:"status",children:m}):null,x&&x.length?(0,a.jsx)("ul",{className:"prof-list",children:x.map(e=>(0,a.jsxs)("li",{children:[e.email," ",(0,a.jsx)("button",{type:"button",className:"linklike",onClick:()=>void del(e.email),children:"quitar"})]},e.email))}):null]})]})}`;

patch(findChunk("Lista de correos autorizados ("), [
  // Entrar: el revisor también pasa, con rev=true.
  [`"profesor"!==e.estado.rol?`, `"profesor"!==e.estado.rol&&"revisor"!==e.estado.rol?`],
  [`(0,a.jsx)(C,{email:e.estado.email,onSignOut:()=>void e.signOut()})`, `(0,a.jsx)(C,{email:e.estado.email,onSignOut:()=>void e.signOut(),rev:"revisor"===e.estado.rol})`],
  [`function C({email:e,onSignOut:l}){`, `${REVBOX}function C({email:e,onSignOut:l,rev:__rev}){`],
  [`children:["Panel del profesor · ",e]`, `children:[__rev?"Revisión del aula · solo lectura · ":"Panel del profesor · ",e]`],
  // Tabla de grupos: sin código de grupo, sin correos (solo cuántos miembros).
  [`(0,a.jsx)("th",{scope:"col",children:"Código"}),`, `__rev?null:(0,a.jsx)("th",{scope:"col",children:"Código"}),`],
  [`(0,a.jsx)("td",{children:e.codigo}),`, `__rev?null:(0,a.jsx)("td",{children:e.codigo}),`],
  [`children:v.filter(a=>a.equipo_id===e.id).map(e=>e.email).join(", ")||"—"`, `children:__rev?String(v.filter(a=>a.equipo_id===e.id).length):v.filter(a=>a.equipo_id===e.id).map(e=>e.email).join(", ")||"—"`],
  ["${w(t.updated_at)} \\xb7 ${t.updated_by??\"\"}", "${w(t.updated_at)}${__rev?\"\":\" \\xb7 \"+(t.updated_by??\"\")}"],
  [`(0,a.jsx)("td",{colSpan:7,children:"Todavía no hay grupos."})`, `(0,a.jsx)("td",{colSpan:__rev?6:7,children:"Todavía no hay grupos."})`],
  // Coevaluación, SABI, datos de investigación y lista de correos: solo el profesor. Revisores: sección nueva.
  [`(0,a.jsx)("h2",{className:"h3",children:"Coevaluación dentro del grupo (WebPA)"}),`, `...(__rev?[]:[(0,a.jsx)("h2",{className:"h3",children:"Coevaluación dentro del grupo (WebPA)"}),`],
  [`(0,a.jsxs)("h2",{className:"h3",children:["Lista de correos autorizados (`, `(0,a.jsx)(__RevBox,{}),(0,a.jsxs)("h2",{className:"h3",children:["Lista de correos autorizados (`],
  [`]}),A?(0,a.jsxs)("section",{id:"prof-vista"`, `])]}),A?(0,a.jsxs)("section",{id:"prof-vista"`],
]);

// ---------- Páginas del caso (/caso/…): el revisor ve un aviso con enlace al panel ----------
patch(findChunk(`"Correo fuera de la lista"`), [
  [`"profesor"===n.rol?(0,a.jsxs)("div",{className:"aula-box narrow",children:[(0,a.jsx)("h1",{className:"section-title",children:"Has entrado como profesor"}),(0,a.jsx)("p",{className:"intro",children:"Los casos de los grupos y la lista de correos están en el panel del profesor."})`,
   `"profesor"===n.rol||"revisor"===n.rol?(0,a.jsxs)("div",{className:"aula-box narrow",children:[(0,a.jsx)("h1",{className:"section-title",children:"revisor"===n.rol?"Has entrado como revisor":"Has entrado como profesor"}),(0,a.jsx)("p",{className:"intro",children:"revisor"===n.rol?"Los grupos, su avance y sus entregas se ven, en solo lectura, en el panel del aula.":"Los casos de los grupos y la lista de correos están en el panel del profesor."})`],
]);

// ---------- /revisor/ lleva al panel ----------
fs.mkdirSync(path.join(site, "revisor"), { recursive: true });
fs.writeFileSync(path.join(site, "revisor/index.html"), `<!DOCTYPE html><html lang="es"><head><meta charset="utf-8"><title>DEL · Revisión del aula</title><meta name="robots" content="noindex"><meta http-equiv="refresh" content="0;url=/profesor/"></head><body><p><a href="/profesor/">Entrar en la revisión del aula</a></p></body></html>\n`);
console.log("listo");
