/* Generated from Canon G600 capability data. */
#ifndef G680_CAPABILITIES_H
#define G680_CAPABILITIES_H
typedef struct {
    const char *key, *keyword;
    int width,height,top,left,bottom,right,pw,ph,borderless;
} G680Paper;

typedef struct {
    const char *key,*keyword;
    int borderless,minQuality,maxQuality,borderlessMinQuality,borderlessMaxQuality;
} G680Media;

static const G680Paper g680_papers[] = {
 {"Photo4x6","na_index-4x6_4x6in",10160,15240,300,340,500,340,2239,3411,0},
 {"Photo4x6Borderless","na_index-4x6_4x6in",10160,15240,-200,-280,-500,-280,2532,3765,1},
 {"Photo5x7","na_5x7_5x7in",12700,17780,300,340,500,340,2839,4011,0},
 {"Photo5x7Borderless","na_5x7_5x7in",12700,17780,-200,-280,-500,-280,3132,4365,1},
 {"Letter","na_letter_8.5x11in",21590,27940,300,640,500,630,4800,6411,0},
 {"LetterBorderless","na_letter_8.5x11in",21590,27940,-200,-280,-500,-280,5232,6765,1},
 {"A5","iso_a5_148x210mm",14800,21000,300,340,500,340,3335,4771,0},
 {"A4","iso_a4_210x297mm",21000,29700,300,340,500,340,4800,6826,0},
 {"A4Borderless","iso_a4_210x297mm",21000,29700,-200,-280,-500,-280,5092,7181,1},
 {"B5","jis_b5_182x257mm",18200,25700,300,340,500,340,4138,5881,0},
 {"Hagaki","jpn_hagaki_100x148mm",10000,14800,300,340,500,340,2201,3307,0},
 {"HagakiBorderless","jpn_hagaki_100x148mm",10000,14800,-200,-280,-500,-280,2494,3661,1},
 {"L","custom_canon_89x127mm",8900,12700,300,340,500,340,1941,2811,0},
 {"LBorderless","custom_canon_89x127mm",8900,12700,-200,-280,-500,-280,2234,3165,1},
 {"TwoL","custom_canon_127x178mm",12700,17800,300,340,500,340,2839,4015,0},
 {"TwoLBorderless","custom_canon_127x178mm",12700,17800,-200,-280,-500,-280,3132,4370,1},
 {"Card","custom_canon_55x91mm",5500,9100,300,340,500,340,1138,1960,0},
 {"CardBorderless","custom_canon_55x91mm",5500,9100,-200,-280,-500,-280,1431,2314,1},
 {"Photo8x10","custom_canon_203x254mm",20320,25400,300,340,500,340,4639,5811,0},
 {"Photo8x10Borderless","custom_canon_203x254mm",20320,25400,-200,-280,-500,-280,4932,6165,1},
 {"Square5","custom_canon_127x127mm",12700,12700,600,600,600,600,2716,2716,0},
 {"Square5Borderless","custom_canon_127x127mm",12700,12700,-200,-280,-500,-280,3132,3165,1},
 {"Square35","custom_canon_89x89mm",8890,8890,500,500,500,500,1866,1866,0},
 {"Square35Borderless","custom_canon_89x89mm",8890,8890,-200,-280,-500,-280,2234,2267,1},
 {"Legal","na_legal_8.5x14in",21590,35560,300,640,500,630,4800,8211,0},
 {"Env10","na_number-10_4.125x9.5in",10478,24130,800,340,1270,340,2314,5211,0},
 {"EnvDL","iso_dl_110x220mm",11000,22000,800,340,1270,340,2437,4707,0},
 {"Hagaki2","custom_canon_200x148mm",20000,14800,300,340,500,340,4563,3307,0},
 {"A6","iso_a6_105x148mm",10500,14800,300,340,500,340,2319,3307,0},
 {"LegalIndia","custom_canon_215x345mm",21500,34500,300,590,500,590,4800,7960,0},
 {"BOficio","custom_canon_216x355mm",21600,35500,300,640,500,640,4800,8196,0},
 {"MOficio","na_oficio_8.5x13.4in",21590,34100,300,640,500,640,4800,7866,0},
 {"Foolscap","na_foolscap_8.5x13in",21590,33020,300,640,500,630,4800,7611,0},
 {"Executive","na_executive_7.25x10.5in",18415,26670,300,340,500,340,4190,6111,0},
 {"EnvC5","iso_c5_162x229mm",16200,22900,800,560,1270,560,3562,4920,0},
 {"EnvMonarch","na_monarch_3.875x7.5in",9842,19050,800,560,1270,560,2059,4011,0},
 {"EnvYou4","jpn_you4_105x235mm",10500,23500,800,340,1270,340,2319,5062,0},
 {"EnvYou6","jpn_you6_98x190mm",9800,19000,800,340,1270,340,2154,3999,0},
 {"EnvChou3","jpn_chou3_120x235mm",12000,23500,800,340,500,340,2674,5244,0},
 {"EnvChou4","jpn_chou4_90x205mm",9000,20500,800,340,500,340,1965,4535,0},
 {"Photo7x10","custom_canon_7x10in",17780,25400,300,340,500,340,4039,5811,0},
 {"Photo7x10Borderless","custom_canon_7x10in",17780,25400,-200,-280,-500,-280,4332,6165,1},
 {"A4Art35","custom_canon_210x297mm_blank35mm",21000,29700,3500,340,3500,340,4800,5362,0},
 {"LetterArt35","custom_canon_8.5x11in_blank35mm",21590,27940,3500,640,3500,630,4800,4946,0},
 {0}};

static const G680Media g680_media[] = {
 {"Plain","stationery",1,2,3,3,3},
 {"Photo","photographic",1,1,3,1,3},
 {"GlossyII","custom-media-type-canon-3",1,1,3,1,3},
 {"SemiGloss","custom-media-type-canon-6",1,2,3,2,3},
 {"HighRes","custom-media-type-canon-9",0,2,3,2,3},
 {"IJHagaki","custom-media-type-canon-11",1,2,3,2,3},
 {"Hagaki","custom-media-type-canon-12",1,2,3,2,3},
 {"HagakiK","custom-media-type-canon-13",1,2,3,2,3},
 {"Glossy","custom-media-type-canon-14",1,2,3,2,3},
 {"Matte","custom-media-type-canon-15",1,2,3,2,3},
 {"Luster","custom-media-type-canon-17",1,2,3,2,3},
 {"Envelope","custom-media-type-canon-18",0,2,3,2,3},
 {"CardStock","custom-media-type-canon-49",1,2,2,2,2},
 {"Greeting","custom-media-type-canon-45",1,2,2,2,2},
 {"LightFabric","custom-media-type-canon-56",0,2,2,2,2},
 {"DarkFabric","custom-media-type-canon-57",0,2,2,2,2},
 {"FineArtRough","custom-media-type-canon-54",1,2,2,2,2},
 {"OtherPhoto","custom-media-type-canon-62",1,2,3,2,3},
 {0}};

static const int g680_extension_margins[4][4] = {
 {0,0,0,0},
 {-67,-100,-167,-100},
 {-130,-180,-334,-180},
 {-200,-280,-500,-280},
};
#endif
