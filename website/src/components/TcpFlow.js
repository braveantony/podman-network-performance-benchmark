// TCP 傳輸圖：時間由上往下，左邊是 client，右邊是 server，中間的箭頭是封包。
import React from 'react';
import useBaseUrl from '@docusaurus/useBaseUrl';
import './diagrams.css';

// data：資料送到；reply：回覆；lost：資料沒送到
function Arrow({type}) {
  return (
    <svg className={`tf-arrow tf-${type}`} viewBox="0 0 120 20" aria-hidden="true">
      {type === 'reply' && <><path className="tf-line" d="M118 10H12" /><path className="tf-head" d="M2 10l14-8v16z" /></>}
      {type === 'data' && <><path className="tf-line" d="M2 10H108" /><path className="tf-head" d="M118 10l-14-8v16z" /></>}
      {type === 'lost' && <><path className="tf-line" d="M2 10H58" /><path className="tf-cross" d="M64 3l14 14M78 3L64 17" /></>}
    </svg>
  );
}

function Buffer({used}) {
  return (
    <span className="tf-buffer">
      <span className="tf-gauge"><span style={{width: `${used}%`}} /></span>
      <span className="tf-gauge-text">{used} / 100 KB</span>
    </span>
  );
}

function Card({text, buffer}) {
  if (!text && buffer === undefined) return <div />;
  return <div className="tf-card">{text && <span>{text}</span>}{buffer !== undefined && <Buffer used={buffer} />}</div>;
}

function Peer({name}) {
  return (
    <div className="tf-peer">
      <span className="np-marker np-process"><img src={useBaseUrl(`/img/devices/${name}.webp`)} alt="" width="320" height="320" /></span>
      <span className="np-name">{name}</span>
    </div>
  );
}

export default function TcpFlow({label, steps}) {
  return (
    <figure className="np-figure" aria-label={label}>
      <div className="tf">
        <div className="tf-row tf-peers"><span /><Peer name="client" /><span /><Peer name="server" /></div>
        <ol>
          {steps.map((s, i) => (
            <li key={s.name}>
              <div className="tf-title"><span className="sf-num">{i + 1}</span><strong>{s.name}</strong></div>
              <div className="tf-row">
                <span />
                <Card text={s.client} />
                <div className="tf-arrows">{(s.arrows || []).map((type, j) => <Arrow key={j} type={type} />)}</div>
                <Card text={s.server} buffer={s.buffer} />
              </div>
            </li>
          ))}
        </ol>
      </div>
    </figure>
  );
}
