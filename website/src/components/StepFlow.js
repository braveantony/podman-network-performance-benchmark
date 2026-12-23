// 流程圖：依序的步驟，最後分成幾種結果。
import React from 'react';
import './diagrams.css';

export default function StepFlow({label, steps, outcomes}) {
  return (
    <figure className="np-figure" aria-label={label}>
      <div className="sf-row">
        <ol className="sf-steps">
          {steps.map((step, i) => <li key={step}><span className="sf-num">{i + 1}</span><span>{step}</span></li>)}
        </ol>
        <ul className="sf-outcomes">
          {outcomes.map((o) => (
            <li key={o.name} className={o.ok ? 'sf-ok' : 'sf-no'}><strong>{o.name}</strong><span>{o.text}</span></li>
          ))}
        </ul>
      </div>
    </figure>
  );
}
