#!/usr/bin/env python3
"""Aggregate craft-anything evidence JSON into one compact facts.json.

The Markdown report only keeps one line per evidence record; the evidence JSON
holds the real payload (page facts, scripts, network, JS endpoints). This
extracts the small, high-signal fields so the bot can write an honest Arabic
summary. Usage: facts.py EVIDENCE_DIR OUT_JSON
"""
import json
import os
import sys
from urllib.parse import urlparse


def host(u):
    try:
        h = urlparse(u).netloc
    except Exception:
        return ''
    return h[4:] if h.startswith('www.') else h


def main(evdir, out):
    facts = {}
    ops = []
    for root, _dirs, files in os.walk(evdir):
        for fn in files:
            try:
                with open(os.path.join(root, fn)) as fh:
                    ev = json.load(fh)
            except Exception:
                continue
            op = ev.get('operation')
            r = ev.get('result') or {}
            if not isinstance(r, dict):
                continue
            ops.append(op)
            if op == 'web_site_open':
                f = r.get('facts') or {}
                for k in ('title', 'url', 'lang', 'elements', 'links', 'forms', 'images'):
                    if f.get(k) is not None:
                        facts['page_' + k] = f[k]
                h = r.get('health') or {}
                facts['load_errors'] = len(h.get('errors') or [])
                facts['failed_requests'] = len(h.get('failed_requests') or [])
            elif op == 'web_page_show':
                scripts = [s for s in (r.get('scripts') or []) if isinstance(s, dict)]
                facts['script_count'] = len(scripts)
                facts['script_hosts'] = sorted({host(s.get('url') or '') for s in scripts if s.get('url')})[:15]
                facts['script_bytes'] = sum(s.get('bytes') or 0 for s in scripts)
                net = r.get('network') or {}
                if net.get('request_count') is not None:
                    facts['network_requests'] = net.get('request_count')
                reqs = net.get('requests') or []
                facts['network_hosts'] = sorted({
                    host(q.get('url') or '') for q in reqs if isinstance(q, dict) and q.get('url')
                })[:15]
                facts['frames'] = len(r.get('frame_origins') or [])
            elif op == 'web_page_js_analyze':
                if r.get('modules_total') is not None:
                    facts['js_modules'] = r.get('modules_total')
                eps = [e for e in (r.get('endpoints') or []) if isinstance(e, dict)]
                facts['js_endpoints'] = len(eps)
                facts['js_endpoint_samples'] = sorted({
                    ((e.get('module') or '?') + ' -> ' + (e.get('api') or e.get('function') or '?'))[:120]
                    for e in eps
                })[:10]
                if r.get('vendors'):
                    facts['js_vendors'] = r['vendors'][:10]
                if r.get('bundlers'):
                    facts['js_bundlers'] = r['bundlers'][:10]
            elif op == 'core_target_open':
                if r.get('format_name'):
                    facts['target_format'] = r['format_name']
                if r.get('plain_english'):
                    facts['target_plain'] = str(r['plain_english'])[:400]
            elif op == 'core_overview_show':
                for k in ('files', 'files_total', 'languages', 'size_bytes', 'dirs'):
                    if r.get(k) is not None:
                        facts.setdefault('repo_' + k, r[k])
    facts['ops'] = sorted({o for o in ops if o})
    with open(out, 'w') as fh:
        json.dump(facts, fh, ensure_ascii=False)


if __name__ == '__main__':
    main(sys.argv[1], sys.argv[2])
