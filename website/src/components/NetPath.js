// 封包路徑圖：一條線貫穿所有元件，外層是主機，內層是 netns。
// 節點寫成 '種類:名稱|補充|圖片'，種類是 process、device、rule。後兩項可省略。
import React from 'react';
import useBaseUrl from '@docusaurus/useBaseUrl';
import './diagrams.css';

const KIND = {process: 'process', device: '裝置', rule: 'kernel 規則'};
// 每個元件的設備圖，由 tools/render/scene.py 渲染
const IMAGE = {client: 'client', server: 'server', pasta: 'forwarder', rootlessport: 'forwarder', veth: 'veth', bridge: 'bridge', lo: 'lo'};

function Device({image}) {
  return <img src={useBaseUrl(`/img/devices/${image}.webp`)} alt="" width="320" height="320" />;
}

function Marker({kind, image}) {
  if (kind === 'rule') {
    return (
      <span className="np-marker np-rule">
        <svg viewBox="0 0 24 24" aria-hidden="true" fill="none" stroke="currentColor"
          strokeWidth="2" strokeLinecap="round" strokeLinejoin="round"><path d="M5 9h13l-3-3M19 15H6l3 3" /></svg>
      </span>
    );
  }
  return <span className={`np-marker np-${kind}`}><Device image={image} /></span>;
}

function Station({spec}) {
  const [, kind, name, note, image] = spec.match(/^(\w+):([^|]+)\|?([^|]*)\|?(.*)$/);
  return (
    <li className="np-station">
      <Marker kind={kind} image={image || IMAGE[name] || 'nic'} />
      <span className="np-text">
        <span className="np-name">{name}</span>
        <span className={`np-kind np-kind-${kind}`}>{KIND[kind]}</span>
        {note && <span className="np-note">{note}</span>}
      </span>
    </li>
  );
}

export default function NetPath({label, hosts}) {
  return (
    <figure className="np-figure" aria-label={label}>
      <div className="np-row">
        {hosts.map((host) => {
          const count = host.spaces.reduce((n, s) => n + s.nodes.length, 0);
          return (
            <section key={host.name} className={`np-host np-${host.name}`} style={{'--n': count}}>
              <div className="np-host-name"><Device image="host" />{host.name}</div>
              <div className="np-spaces">
                {host.spaces.map((space) => (
                  <div key={space.name} className="np-space" style={{'--n': space.nodes.length}}>
                    <div className="np-space-name">{space.name}</div>
                    <ol className="np-stations">{space.nodes.map((spec, i) => <Station key={i} spec={spec} />)}</ol>
                  </div>
                ))}
              </div>
            </section>
          );
        })}
      </div>
    </figure>
  );
}

export function Legend() {
  const rows = [
    ['process', 'client', 'process', '執行中的程式，圖片是齒輪。藍色是 client，綠色是 server，橘色是負責轉送資料的程式。'],
    ['device', 'nic', '裝置', '網卡、網路線或交換器。這裡的裝置都是虛擬的，圖片用實體設備來比喻。'],
    ['rule', '', 'kernel 規則', 'kernel 處理封包時套用的規則。'],
  ];
  return (
    <ul className="np-legend">
      {rows.map(([kind, image, name, text]) => (
        <li key={kind}><Marker kind={kind} image={image} /><span><strong>{name}</strong>：{text}</span></li>
      ))}
    </ul>
  );
}
