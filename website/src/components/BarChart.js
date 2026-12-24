// 橫條圖：每種網路一條，顏色分 rootful 和 rootless，滑鼠移上去看範圍，下面可以展開成表格。
import React from 'react';
import results from '../data/results.json';
import './charts.css';

const fmt = (v) => (v >= 1000 ? Math.round(v).toLocaleString('en-US') : v >= 100 ? v.toFixed(0) : v >= 10 ? v.toFixed(1) : v.toFixed(2));

export default function BarChart({data, title, unit, better}) {
  const rows = results[data];
  if (!rows) throw new Error(`沒有這組資料：${data}`);
  const top = Math.max(...rows.map((r) => r.value));
  const range = (r) => `${fmt(r.min)} 到 ${fmt(r.max)}`;
  return (
    <figure className="bc" aria-label={title}>
      <figcaption>
        <strong>{title}</strong>
        <span>{unit}，{better === 'high' ? '越長越好' : '越短越好'}</span>
        <span className="bc-legend"><i className="bc-rootful" />rootful<i className="bc-rootless" />rootless</span>
      </figcaption>
      <div className="bc-rows">
        {rows.map((r) => (
          <div className="bc-row" key={r.name + r.mode} tabIndex={0}>
            <span className="bc-label">{r.name}<small>{r.mode}</small></span>
            <span className="bc-track">
              <span className={`bc-bar bc-${r.mode}`} style={{width: `${(r.value / top) * 84}%`}} />
              <span className="bc-value">{fmt(r.value)}</span>
              <span className="bc-tip" role="tooltip">{r.name}，{r.mode}：中位數 {fmt(r.value)}，每次測量在 {range(r)} 之間</span>
            </span>
          </div>
        ))}
      </div>
      <details>
        <summary>看數字</summary>
        <table>
          <thead><tr><th>網路</th><th>模式</th><th>中位數</th><th>最低到最高</th></tr></thead>
          <tbody>{rows.map((r) => <tr key={r.name + r.mode}><td>{r.name}</td><td>{r.mode}</td><td>{fmt(r.value)}</td><td>{range(r)}</td></tr>)}</tbody>
        </table>
      </details>
    </figure>
  );
}
