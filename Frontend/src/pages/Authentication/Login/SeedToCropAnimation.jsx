import React from 'react';

/**
 * SeedToCropAnimation
 * Seamless 12-second programmatic SVG + CSS keyframe animation positioned
 * on both sides of the centered login card so every stage is clearly visible:
 * 0-2s: Farmer's hands holding dark fertile soil
 * 2-4s: Seed placed into the soil
 * 4-6s: Seed germinating & tiny green sprout emerging
 * 6-8s: Sprout growing into a healthy green plant
 * 8-10s: Plant maturing into a golden paddy crop
 * 10-12s: Mature crop gently swaying in the wind
 */
const SeedToCropAnimation = () => {
  const renderScene = (cx, keyPrefix) => (
    <g key={keyPrefix} transform={`translate(${cx - 600}, 0)`}>
      {/* Stage 1: Farmer's Cupped Hands Holding Rich Dark Soil */}
      <g className="ag-hands">
        <path
          d="M360,575 C395,645 480,685 600,685 C720,685 805,645 840,575 C815,565 780,580 745,605 C695,638 645,645 600,645 C555,645 505,638 455,605 C420,580 385,565 360,575 Z"
          fill="url(#agHandGrad)"
        />
        <path
          d="M425,565 Q510,505 600,515 Q690,505 775,565 Q700,625 600,625 Q500,625 425,565 Z"
          fill="url(#agSoilGrad)"
        />
        <circle cx="520" cy="548" r="5" fill="#7c4d2b" />
        <circle cx="645" cy="542" r="6" fill="#7c4d2b" />
        <circle cx="575" cy="568" r="4.5" fill="#4a2e1b" />
        <circle cx="680" cy="564" r="5" fill="#4a2e1b" />
      </g>

      {/* Base Soil Bed */}
      <ellipse cx="600" cy="555" rx="165" ry="30" fill="url(#agSoilGrad)" />

      {/* Stage 2: Seed Placed into Soil */}
      <g className="ag-seed">
        <ellipse cx="600" cy="532" rx="13" ry="19" fill="#f59e0b" transform="rotate(-12 600 532)" />
        <ellipse cx="597" cy="528" rx="4.5" ry="9" fill="#fef08a" opacity="0.85" transform="rotate(-12 597 528)" />
      </g>

      {/* Stage 3: Tiny Green Sprout Emerging */}
      <g className="ag-sprout">
        <path
          d="M600,545 Q598,485 602,445"
          stroke="url(#agStemGrad)"
          strokeWidth="8"
          strokeLinecap="round"
          fill="none"
        />
        <path d="M601,458 Q562,425 535,442 Q558,475 601,458 Z" fill="#86efac" />
        <path d="M602,450 Q642,415 668,434 Q644,468 602,450 Z" fill="#4ade80" />
      </g>

      {/* Stage 4: Healthy Growing Green Plant */}
      <g className="ag-plant">
        <path
          d="M600,548 Q595,420 602,300"
          stroke="url(#agStemGrad)"
          strokeWidth="10"
          strokeLinecap="round"
          fill="none"
        />
        <path d="M599,485 Q535,442 492,468 Q535,505 599,485 Z" fill="#22c55e" />
        <path d="M600,448 Q668,405 712,432 Q668,470 600,448 Z" fill="#4ade80" />
        <path d="M599,395 Q528,342 480,375 Q528,415 599,395 Z" fill="#86efac" />
        <path d="M601,358 Q672,308 718,342 Q670,382 601,358 Z" fill="#4ade80" />
        <path d="M602,302 Q578,245 602,210 Q626,245 602,302 Z" fill="#bbf7d0" />
      </g>

      {/* Stage 5 & 6: Mature Golden Paddy Crop Swaying in Wind */}
      <g className="ag-paddy">
        <path
          d="M600,550 Q595,380 614,205"
          stroke="#eab308"
          strokeWidth="8"
          strokeLinecap="round"
          fill="none"
        />
        <path
          d="M586,550 Q552,395 530,240"
          stroke="#ca8a04"
          strokeWidth="6.5"
          strokeLinecap="round"
          fill="none"
        />
        <path
          d="M614,550 Q652,395 678,235"
          stroke="#ca8a04"
          strokeWidth="6.5"
          strokeLinecap="round"
          fill="none"
        />
        <path d="M596,455 Q525,415 482,455 Q538,475 596,455 Z" fill="#84cc16" />
        <path d="M608,432 Q685,392 728,432 Q670,452 608,432 Z" fill="#a3e635" />

        <path d="M614,205 Q642,158 682,192 Q658,240 614,205 Z" fill="url(#agGoldGrad)" />
        <path d="M530,240 Q502,192 465,224 Q490,272 530,240 Z" fill="url(#agGoldGrad)" />
        <path d="M678,235 Q710,188 746,222 Q720,268 678,235 Z" fill="url(#agGoldGrad)" />
      </g>
    </g>
  );

  return (
    <div
      aria-hidden="true"
      className="fixed inset-0 z-0 w-screen h-screen overflow-hidden pointer-events-none select-none bg-[#0b2b20]"
    >
      <style>{`
        @keyframes agHandsCycle {
          0%, 100% { opacity: 1; transform: translateY(0px) scale(1); }
          18% { opacity: 1; transform: translateY(0px) scale(1); }
          32% { opacity: 0.4; transform: translateY(16px) scale(0.98); }
          88% { opacity: 0.35; transform: translateY(16px) scale(0.98); }
          96% { opacity: 0.9; transform: translateY(0px) scale(1); }
        }

        @keyframes agSeedDrop {
          0%, 12% { opacity: 0; transform: translateY(-95px) scale(0.85); }
          18% { opacity: 1; transform: translateY(-60px) scale(1); }
          30% { opacity: 1; transform: translateY(0px) scale(1); }
          38% { opacity: 0.85; transform: translateY(6px) scale(0.92); }
          45%, 100% { opacity: 0; transform: translateY(8px) scale(0.7); }
        }

        @keyframes agSproutGrow {
          0%, 30% { opacity: 0; transform: scaleY(0.05) scaleX(0.6); }
          36% { opacity: 1; transform: scaleY(0.4) scaleX(0.85); }
          50% { opacity: 1; transform: scaleY(1) scaleX(1); }
          68% { opacity: 0.85; transform: scaleY(1.1) scaleX(1.05); }
          76%, 100% { opacity: 0; transform: scaleY(1.1) scaleX(1.05); }
        }

        @keyframes agGreenPlant {
          0%, 48% { opacity: 0; transform: scaleY(0.2) scaleX(0.7); }
          56% { opacity: 1; transform: scaleY(0.75) scaleX(0.95); }
          68% { opacity: 1; transform: scaleY(1) scaleX(1); }
          82% { opacity: 0.35; transform: scaleY(1.04) scaleX(1); }
          92%, 100% { opacity: 0; transform: scaleY(1.04) scaleX(1); }
        }

        @keyframes agGoldenPaddy {
          0%, 64% { opacity: 0; transform: scaleY(0.65) rotate(0deg); }
          74% { opacity: 1; transform: scaleY(1) rotate(0deg); }
          84% { opacity: 1; transform: scaleY(1) rotate(2.8deg); }
          90% { opacity: 1; transform: scaleY(1) rotate(-2.4deg); }
          95% { opacity: 0.9; transform: scaleY(1) rotate(1.6deg); }
          100% { opacity: 0; transform: scaleY(0.98) rotate(0deg); }
        }

        @keyframes agWindParticles {
          0% { opacity: 0; transform: translateX(-40px) translateY(0px); }
          20% { opacity: 0.65; }
          80% { opacity: 0.65; }
          100% { opacity: 0; transform: translateX(120px) translateY(-18px); }
        }

        .ag-hands { transform-origin: 600px 620px; animation: agHandsCycle 12s ease-in-out infinite; }
        .ag-seed { transform-origin: 600px 532px; animation: agSeedDrop 12s ease-in-out infinite; }
        .ag-sprout { transform-origin: 600px 540px; animation: agSproutGrow 12s ease-in-out infinite; }
        .ag-plant { transform-origin: 600px 540px; animation: agGreenPlant 12s ease-in-out infinite; }
        .ag-paddy { transform-origin: 600px 545px; animation: agGoldenPaddy 12s ease-in-out infinite; }
        .ag-wind { animation: agWindParticles 6s ease-in-out infinite; }

        @media (prefers-reduced-motion: reduce) {
          .ag-hands, .ag-seed, .ag-sprout, .ag-plant, .ag-paddy, .ag-wind {
            animation: none !important;
          }
          .ag-hands { opacity: 0.45; }
          .ag-seed, .ag-sprout, .ag-plant { opacity: 0; }
          .ag-paddy { opacity: 1; }
        }
      `}</style>

      <svg
        viewBox="0 0 1200 800"
        preserveAspectRatio="xMidYMid slice"
        className="w-full h-full object-cover"
      >
        <defs>
          <linearGradient id="agSky" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stopColor="#0d3b2e" />
            <stop offset="55%" stopColor="#14533f" />
            <stop offset="100%" stopColor="#1b4332" />
          </linearGradient>
          <radialGradient id="agSunGlow" cx="50%" cy="28%" r="55%">
            <stop offset="0%" stopColor="#fef08a" stopOpacity="0.34" />
            <stop offset="55%" stopColor="#34d399" stopOpacity="0.16" />
            <stop offset="100%" stopColor="#0b2b20" stopOpacity="0" />
          </radialGradient>
          <linearGradient id="agSoilGrad" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stopColor="#6b4226" />
            <stop offset="50%" stopColor="#422614" />
            <stop offset="100%" stopColor="#261409" />
          </linearGradient>
          <linearGradient id="agHandGrad" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0%" stopColor="#e0a96d" />
            <stop offset="100%" stopColor="#a46934" />
          </linearGradient>
          <linearGradient id="agStemGrad" x1="0" y1="1" x2="0" y2="0">
            <stop offset="0%" stopColor="#22c55e" />
            <stop offset="100%" stopColor="#86efac" />
          </linearGradient>
          <linearGradient id="agGoldGrad" x1="0" y1="0" x2="0" y2="1">
            <stop offset="0%" stopColor="#fef9c3" />
            <stop offset="55%" stopColor="#facc15" />
            <stop offset="100%" stopColor="#ca8a04" />
          </linearGradient>
        </defs>

        <rect width="1200" height="800" fill="url(#agSky)" />
        <rect width="1200" height="800" fill="url(#agSunGlow)" />

        {/* Distant Rolling Hills */}
        <path
          d="M0,590 Q280,520 600,565 T1200,550 L1200,800 L0,800 Z"
          fill="#113d2d"
          opacity="0.8"
        />
        <path
          d="M0,635 Q350,580 720,620 T1200,605 L1200,800 L0,800 Z"
          fill="#0c2e22"
          opacity="0.92"
        />

        {/* Ambient Wind Motes */}
        <g className="ag-wind" fill="#fef08a" opacity="0.6">
          <circle cx="220" cy="280" r="3" />
          <circle cx="380" cy="210" r="2.5" />
          <circle cx="840" cy="260" r="3" />
          <circle cx="990" cy="195" r="2.5" />
        </g>

        {/* Left & Right Scenes flanking the centered login card */}
        {renderScene(220, 'left')}
        {renderScene(980, 'right')}
      </svg>

      {/* Very light overlay to preserve contrast without obscuring the illustration */}
      <div className="absolute inset-0 bg-black/15 pointer-events-none" />
    </div>
  );
};

export default SeedToCropAnimation;
