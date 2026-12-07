import { useState } from "react";
import { BookOpen, Copy, Plus } from "lucide-react";
import { EmptyState } from "@/core/ui";
import { getArticle, saveArticle, saveCategory, useArticles, useCategories, useDeskSettings, type DeskArticleRow } from "../lib/desk-hooks";

type Draft = { id?: string; title: string; body: string; category: string; published: boolean };

export function HelpCentrePage({ canEdit, canManage }: { canEdit: boolean; canManage: boolean }) {
  const { articles, error, reload } = useArticles();
  const { categories, reload: reloadCats } = useCategories();
  const { settings } = useDeskSettings();
  const [d, setD] = useState<Draft | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [cat, setCat] = useState<{ id?: string; name: string; description: string; active: boolean } | null>(null);
  const [copied, setCopied] = useState(false);
  const link = settings?.portal_enabled && settings.portal_key ? `${window.location.origin}/help-centre/${settings.portal_key}` : null;

  const open = async (a: DeskArticleRow) => {
    const full = await getArticle(a.id);
    if (full) setD({ id: full.id, title: full.title, body: full.body, category: full.category_id ?? "", published: full.is_published });
  };
  const save = async (remove = false) => {
    if (!d) return;
    const r = await saveArticle({ id: d.id, title: d.title, body: d.body, category: d.category || null, published: remove ? false : d.published, active: !remove });
    if (r) setErr(r); else { setD(null); setErr(null); await reload(); await reloadCats(); }
  };
  const saveCat = async () => {
    if (!cat) return;
    const r = await saveCategory({ id: cat.id, name: cat.name, description: cat.description, active: cat.active });
    if (r) setErr(r); else { setCat(null); setErr(null); await reloadCats(); }
  };

  return (
    <div className="h-full overflow-y-auto p-4 md:p-6">
      <div className="mx-auto max-w-3xl space-y-4">
        <div className="flex flex-wrap items-center gap-2">
          <h2 className="flex-1 text-base font-semibold text-slate-900 dark:text-slate-100">Help centre</h2>
          {canManage && <button className="btn-secondary" onClick={() => setCat({ name: "", description: "", active: true })}><Plus className="h-4 w-4" />Add category</button>}
          {canEdit && <button className="btn-primary" onClick={() => setD({ title: "", body: "", category: "", published: false })}><Plus className="h-4 w-4" />Write article</button>}
        </div>
        {link ? (
          <div className="panel flex flex-wrap items-center gap-2 !p-3 text-sm">
            <span className="text-slate-500">Your public help centre:</span>
            <a className="break-all text-blue-600 hover:underline" href={link} target="_blank" rel="noreferrer">{link}</a>
            <button className="btn-secondary !py-1" onClick={async () => { await navigator.clipboard.writeText(link); setCopied(true); setTimeout(() => setCopied(false), 2000); }}><Copy className="h-4 w-4" />{copied ? "Copied" : "Copy"}</button>
          </div>
        ) : (
          <p className="panel !p-3 text-sm text-slate-500">Your help centre is switched off, so customers can't see these articles yet. Turn it on in Settings, under Help centre and replies.</p>
        )}
        {error && <p className="text-sm text-rose-600">{error}</p>}
        {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}

        {cat && (
          <div className="panel space-y-3 !p-4">
            <div><label className="label" htmlFor="c-n">Category name</label><input id="c-n" className="input" maxLength={80} value={cat.name} onChange={(e) => setCat({ ...cat, name: e.target.value })} /></div>
            <div><label className="label" htmlFor="c-d">Short description</label><input id="c-d" className="input" maxLength={300} value={cat.description} onChange={(e) => setCat({ ...cat, description: e.target.value })} /></div>
            <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={cat.active} onChange={(e) => setCat({ ...cat, active: e.target.checked })} />Show on the help centre</label>
            <div className="flex gap-2"><button className="btn-primary" onClick={saveCat}>Save category</button><button className="btn-secondary" onClick={() => { setCat(null); setErr(null); }}>Cancel</button></div>
          </div>
        )}
        {categories.length > 0 && (
          <div className="flex flex-wrap gap-2">
            {categories.map((c) => (
              <button key={c.id} className={`chip ${c.is_active ? "bg-slate-100 text-slate-700" : "bg-slate-50 text-slate-400"}`} disabled={!canManage}
                onClick={() => setCat({ id: c.id, name: c.name, description: c.description ?? "", active: c.is_active })}>{c.name} · {c.articles}</button>
            ))}
          </div>
        )}

        {d && (
          <div className="panel space-y-3 !p-4">
            <div><label className="label" htmlFor="a-t">Title</label><input id="a-t" className="input" maxLength={150} value={d.title} onChange={(e) => setD({ ...d, title: e.target.value })} /></div>
            <div><label className="label" htmlFor="a-c">Category</label>
              <select id="a-c" className="input" value={d.category} onChange={(e) => setD({ ...d, category: e.target.value })}>
                <option value="">No category</option>{categories.filter((c) => c.is_active || c.id === d.category).map((c) => <option key={c.id} value={c.id}>{c.name}</option>)}
              </select></div>
            <div><label className="label" htmlFor="a-b">Article</label><textarea id="a-b" className="input min-h-[220px]" maxLength={30000} value={d.body} onChange={(e) => setD({ ...d, body: e.target.value })} />
              <p className="mt-1 text-xs text-slate-400">Plain text. Leave a blank line between paragraphs.</p></div>
            <label className="flex items-center gap-2 text-sm"><input type="checkbox" checked={d.published} onChange={(e) => setD({ ...d, published: e.target.checked })} />Published (visible to customers)</label>
            <div className="flex gap-2">
              <button className="btn-primary" onClick={() => save(false)}>Save article</button>
              {d.id && <button className="btn-secondary" onClick={() => save(true)}>Remove</button>}
              <button className="btn-secondary" onClick={() => { setD(null); setErr(null); }}>Cancel</button>
            </div>
          </div>
        )}

        {articles.length === 0 && !error ? (
          <div className="panel"><EmptyState icon={<BookOpen className="h-5 w-5" />} title="No articles yet" description="Write answers to the questions customers ask most. They can find them without raising a ticket." /></div>
        ) : (
          <div className="panel divide-y divide-slate-100 overflow-hidden !p-0 dark:divide-slate-700">
            {articles.map((a) => (
              <div key={a.id} className="flex flex-wrap items-center gap-3 px-4 py-3">
                <div className="min-w-0 flex-1">
                  <p className="truncate text-sm font-medium text-slate-900 dark:text-slate-100">{a.title}</p>
                  <p className="text-xs text-slate-500">{a.category ?? "No category"} · {a.is_published ? "Published" : "Draft"} · {a.views} view{a.views === 1 ? "" : "s"} · {a.helpful_yes} found helpful, {a.helpful_no} did not</p>
                </div>
                {canEdit && <button className="btn-secondary !py-1" onClick={() => void open(a)}>Edit</button>}
              </div>
            ))}
          </div>
        )}
      </div>
    </div>
  );
}
