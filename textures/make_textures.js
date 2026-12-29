// Regenerates the piece textures in this folder.  Run:  node make_textures.js
// Edit the palettes in PIECE_SETS below (or replace any .svg by hand) to restyle a theme.
// ---- piece set core (shared by the page and make_textures.js) ----
const PLINTH='<rect x="22" y="85" width="56" height="9" rx="3"/><rect x="28" y="77" width="44" height="9" rx="3"/>';
const PIECE_SHAPES={
  P:'<circle cx="50" cy="28" r="13"/><rect x="35" y="42" width="30" height="8" rx="4"/><path d="M39,78 C40,65 44,57 45,49 L55,49 C56,57 60,65 61,78 Z"/>',
  R:'<path d="M30,17 H41 V25 H45.5 V17 H54.5 V25 H59 V17 H70 V37 H30 Z"/><path d="M34,36 H66 L63,44 H37 Z"/><path d="M38,43 H62 L66,78 H34 Z"/>',
  N:'<path d="M30,78 C30,71 31,65 35,60 C39,56 43,53 43,50 C39,52 33,53 28,52 C22,51 15,48 15,43 C15,39 19,35 25,31 C28,29 31,27 33,24 L34,9 L42,17 C47,13 56,12 63,17 L68,20 L67,25 L73,29 L71,35 L76,41 L73,47 L75,55 C74,64 71,71 72,78 Z"/>',
  B:'<circle cx="50" cy="9" r="4.5"/><path d="M50,13 C62,23 67,32 62,41 C60,45 57,47 55,49 H45 C43,47 40,45 38,41 C33,32 38,23 50,13 Z"/><rect x="36" y="48" width="28" height="8" rx="4"/><path d="M41,55 H59 C60,65 63,72 65,78 H35 C37,72 40,65 41,55 Z"/>',
  Q:'<circle cx="31" cy="25" r="4"/><circle cx="40.5" cy="19" r="4"/><circle cx="50" cy="16" r="4"/><circle cx="59.5" cy="19" r="4"/><circle cx="69" cy="25" r="4"/><path d="M35,57 L31,27 L36,46 L40.5,21 L45,42 L50,18 L55,42 L59.5,21 L64,46 L69,27 L65,57 Z"/><rect x="33" y="55" width="34" height="8" rx="4"/><path d="M39,62 H61 C62,68 64,73 66,78 H34 C36,73 38,68 39,62 Z"/>',
  K:'<rect x="46" y="5" width="8" height="26" rx="2"/><rect x="38" y="12" width="24" height="8" rx="2"/><path d="M33,53 C30,40 38,30 50,30 C62,30 70,40 67,53 Z"/><rect x="31" y="51" width="38" height="9" rx="4.5"/><path d="M38,59 H62 C63,66 65,72 67,78 H33 C35,72 37,66 38,59 Z"/>'
};
// junction lines / small details (stroked with the "ink" colour)
const PIECE_DETAIL={
  P:'<path d="M37,50 H63"/>',
  R:'<path d="M31,36.5 H69"/><path d="M37,44 H63"/>',
  N:'<path d="M57,23 C64,32 64,46 60,60"/><path d="M37,33 C42,38 43,45 42,50"/><path d="M17,47 L27,48.5"/>',
  B:'<path d="M37,56 H63"/><path d="M46,36 L55,25"/>',
  Q:'<path d="M34,63 H66"/><path d="M36,56 H64"/>',
  K:'<path d="M32,60 H68"/><path d="M34,52 H66"/>'
};
function ornamentSvg(set){
  const c=set.ornColor,k=set.orn;
  if(k==='band')return '<rect x="31" y="80" width="38" height="3.4" rx="1.7" fill="'+c+'"/>';
  if(k==='dots')return [40,50,60].map(x=>'<circle cx="'+x+'" cy="81.5" r="2.4" fill="'+c+'"/>').join('');
  if(k==='leaves')return '<path d="M35,83 C34,79 39,77.5 45,78.5 C45,82.5 40,84.5 35,83 Z" fill="'+c+'"/><path d="M65,83 C66,79 61,77.5 55,78.5 C55,82.5 60,84.5 65,83 Z" fill="'+c+'"/>';
  if(k==='waves')return '<path d="M31,81.5 Q35,77.5 39,81.5 T47,81.5 T55,81.5 T63,81.5 T69,81.5" fill="none" stroke="'+c+'" stroke-width="2.4" stroke-linecap="round"/>';
  if(k==='stars')return [38,50,62].map(x=>'<path d="M'+x+',77.5 L'+(x+1.3)+',80.2 L'+(x+4)+',81.5 L'+(x+1.3)+',82.8 L'+x+',85.5 L'+(x-1.3)+',82.8 L'+(x-4)+',81.5 L'+(x-1.3)+',80.2 Z" fill="'+c+'"/>').join('');
  if(k==='sun')return '<path d="M42,84.5 A8,8 0 0 1 58,84.5 Z" fill="'+c+'"/>';
  return '';
}
function gemSvg(type,set){
  const g=set.accent;
  if(type==='K')return '<circle cx="50" cy="41" r="4.2" fill="'+g+'"/>';
  if(type==='Q')return [[31,25],[40.5,19],[50,16],[59.5,19],[69,25]].map(p=>'<circle cx="'+p[0]+'" cy="'+p[1]+'" r="2.1" fill="'+g+'"/>').join('');
  if(type==='B')return '<circle cx="50" cy="9" r="2.2" fill="'+g+'"/>';
  return '';
}
function buildPieceSvg(color,type,set){
  const P=color==='w'?set.white:set.black;
  const ink=color==='w'?P.line:P.halo;
  const shapes=PIECE_SHAPES[type]+PLINTH;
  let s='<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100" width="100" height="100">';
  s+='<defs><linearGradient id="f" gradientUnits="userSpaceOnUse" x1="22" y1="0" x2="78" y2="0"><stop offset="0" stop-color="'+P.hi+'"/><stop offset="0.45" stop-color="'+P.base+'"/><stop offset="1" stop-color="'+P.shade+'"/></linearGradient></defs>';
  if(color==='b')s+='<g fill="none" stroke="'+P.halo+'" stroke-width="11" stroke-linejoin="round">'+shapes+'</g>';
  s+='<g fill="none" stroke="'+P.line+'" stroke-width="5" stroke-linejoin="round">'+shapes+'</g>';
  s+='<g fill="url(#f)">'+shapes+'</g>';
  s+='<g fill="none" stroke="'+ink+'" stroke-width="2" stroke-linecap="round" opacity="0.6">'+PIECE_DETAIL[type]+'<path d="M30,86 H70"/></g>';
  if(type==='N')s+='<circle cx="37" cy="29.5" r="3.4" fill="'+ink+'"/><circle cx="18.5" cy="42.5" r="1.8" fill="'+ink+'"/>';
  s+=ornamentSvg(set)+gemSvg(type,set);
  return s+'</svg>';
}
const PIECE_SETS={
  classic:{orn:'band',ornColor:'#c8a24a',accent:'#c8a24a',
    white:{hi:'#fffaf0',base:'#f1e1ba',shade:'#c9b184',line:'#3b2412'},
    black:{hi:'#6a5240',base:'#2e2016',shade:'#16100a',line:'#0c0704',halo:'#f2e0b0'}},
  tropical:{orn:'dots',ornColor:'#ff7a5c',accent:'#ff7a5c',
    white:{hi:'#fffef4',base:'#ffefc4',shade:'#f0cd8c',line:'#07302c'},
    black:{hi:'#23a088',base:'#0e5c52',shade:'#063a34',line:'#021a17',halo:'#ffdcae'}},
  forest:{orn:'leaves',ornColor:'#7fb069',accent:'#d4a24a',
    white:{hi:'#fdfbee',base:'#e6ebcb',shade:'#b9c490',line:'#1b3016'},
    black:{hi:'#587a49',base:'#2b4226',shade:'#132010',line:'#070f05',halo:'#e2ecb8'}},
  ocean:{orn:'waves',ornColor:'#f2a65a',accent:'#f2a65a',
    white:{hi:'#f9feff',base:'#d6eef6',shade:'#9bc9da',line:'#06293a'},
    black:{hi:'#3a84a2',base:'#12485f',shade:'#082a3a',line:'#031620',halo:'#c2eaf4'}},
  midnight:{orn:'stars',ornColor:'#7ea3d6',accent:'#7ea3d6',
    white:{hi:'#ffffff',base:'#e8eaf0',shade:'#a9aebc',line:'#10121a'},
    black:{hi:'#59606f',base:'#242831',shade:'#0e1015',line:'#040508',halo:'#d2d9e8'}},
  sunset:{orn:'sun',ornColor:'#ff9d4d',accent:'#ff9d4d',
    white:{hi:'#fff8ee',base:'#ffdcb4',shade:'#f0aa80',line:'#3a1426'},
    black:{hi:'#8a3c5c',base:'#3e1730',shade:'#1d0a16',line:'#10040b',halo:'#ffcca4'}}
};

// ---- writer ----
const fs=require('fs'),path=require('path');
for(const theme of Object.keys(PIECE_SETS)){
  const dir=path.join(__dirname,theme);
  fs.mkdirSync(dir,{recursive:true});
  for(const color of ['w','b'])for(const type of ['K','Q','R','B','N','P']){
    fs.writeFileSync(path.join(dir,color+type+'.svg'),buildPieceSvg(color,type,PIECE_SETS[theme]));
  }
  console.log('wrote '+theme);
}
