-- More than 255 cases in a `switch`, conditions in a `case` and cases in an enum (0.5.11 review).
use t 'test'

type E enum:
    case v0
    case v1
    case v2
    case v3
    case v4
    case v5
    case v6
    case v7
    case v8
    case v9
    case v10
    case v11
    case v12
    case v13
    case v14
    case v15
    case v16
    case v17
    case v18
    case v19
    case v20
    case v21
    case v22
    case v23
    case v24
    case v25
    case v26
    case v27
    case v28
    case v29
    case v30
    case v31
    case v32
    case v33
    case v34
    case v35
    case v36
    case v37
    case v38
    case v39
    case v40
    case v41
    case v42
    case v43
    case v44
    case v45
    case v46
    case v47
    case v48
    case v49
    case v50
    case v51
    case v52
    case v53
    case v54
    case v55
    case v56
    case v57
    case v58
    case v59
    case v60
    case v61
    case v62
    case v63
    case v64
    case v65
    case v66
    case v67
    case v68
    case v69
    case v70
    case v71
    case v72
    case v73
    case v74
    case v75
    case v76
    case v77
    case v78
    case v79
    case v80
    case v81
    case v82
    case v83
    case v84
    case v85
    case v86
    case v87
    case v88
    case v89
    case v90
    case v91
    case v92
    case v93
    case v94
    case v95
    case v96
    case v97
    case v98
    case v99
    case v100
    case v101
    case v102
    case v103
    case v104
    case v105
    case v106
    case v107
    case v108
    case v109
    case v110
    case v111
    case v112
    case v113
    case v114
    case v115
    case v116
    case v117
    case v118
    case v119
    case v120
    case v121
    case v122
    case v123
    case v124
    case v125
    case v126
    case v127
    case v128
    case v129
    case v130
    case v131
    case v132
    case v133
    case v134
    case v135
    case v136
    case v137
    case v138
    case v139
    case v140
    case v141
    case v142
    case v143
    case v144
    case v145
    case v146
    case v147
    case v148
    case v149
    case v150
    case v151
    case v152
    case v153
    case v154
    case v155
    case v156
    case v157
    case v158
    case v159
    case v160
    case v161
    case v162
    case v163
    case v164
    case v165
    case v166
    case v167
    case v168
    case v169
    case v170
    case v171
    case v172
    case v173
    case v174
    case v175
    case v176
    case v177
    case v178
    case v179
    case v180
    case v181
    case v182
    case v183
    case v184
    case v185
    case v186
    case v187
    case v188
    case v189
    case v190
    case v191
    case v192
    case v193
    case v194
    case v195
    case v196
    case v197
    case v198
    case v199
    case v200
    case v201
    case v202
    case v203
    case v204
    case v205
    case v206
    case v207
    case v208
    case v209
    case v210
    case v211
    case v212
    case v213
    case v214
    case v215
    case v216
    case v217
    case v218
    case v219
    case v220
    case v221
    case v222
    case v223
    case v224
    case v225
    case v226
    case v227
    case v228
    case v229
    case v230
    case v231
    case v232
    case v233
    case v234
    case v235
    case v236
    case v237
    case v238
    case v239
    case v240
    case v241
    case v242
    case v243
    case v244
    case v245
    case v246
    case v247
    case v248
    case v249
    case v250
    case v251
    case v252
    case v253
    case v254
    case v255
    case v256
    case v257
    case v258
    case v259
    case v260
    case v261
    case v262
    case v263
    case v264
    case v265
    case v266
    case v267
    case v268
    case v269
    case v270
    case v271
    case v272
    case v273
    case v274
    case v275
    case v276
    case v277
    case v278
    case v279
    case v280
    case v281
    case v282
    case v283
    case v284
    case v285
    case v286
    case v287
    case v288
    case v289
    case v290
    case v291
    case v292
    case v293
    case v294
    case v295
    case v296
    case v297
    case v298
    case v299

fn name(i int) -> str:
    switch i:
        case 0 => return 'c0'
        case 1 => return 'c1'
        case 2 => return 'c2'
        case 3 => return 'c3'
        case 4 => return 'c4'
        case 5 => return 'c5'
        case 6 => return 'c6'
        case 7 => return 'c7'
        case 8 => return 'c8'
        case 9 => return 'c9'
        case 10 => return 'c10'
        case 11 => return 'c11'
        case 12 => return 'c12'
        case 13 => return 'c13'
        case 14 => return 'c14'
        case 15 => return 'c15'
        case 16 => return 'c16'
        case 17 => return 'c17'
        case 18 => return 'c18'
        case 19 => return 'c19'
        case 20 => return 'c20'
        case 21 => return 'c21'
        case 22 => return 'c22'
        case 23 => return 'c23'
        case 24 => return 'c24'
        case 25 => return 'c25'
        case 26 => return 'c26'
        case 27 => return 'c27'
        case 28 => return 'c28'
        case 29 => return 'c29'
        case 30 => return 'c30'
        case 31 => return 'c31'
        case 32 => return 'c32'
        case 33 => return 'c33'
        case 34 => return 'c34'
        case 35 => return 'c35'
        case 36 => return 'c36'
        case 37 => return 'c37'
        case 38 => return 'c38'
        case 39 => return 'c39'
        case 40 => return 'c40'
        case 41 => return 'c41'
        case 42 => return 'c42'
        case 43 => return 'c43'
        case 44 => return 'c44'
        case 45 => return 'c45'
        case 46 => return 'c46'
        case 47 => return 'c47'
        case 48 => return 'c48'
        case 49 => return 'c49'
        case 50 => return 'c50'
        case 51 => return 'c51'
        case 52 => return 'c52'
        case 53 => return 'c53'
        case 54 => return 'c54'
        case 55 => return 'c55'
        case 56 => return 'c56'
        case 57 => return 'c57'
        case 58 => return 'c58'
        case 59 => return 'c59'
        case 60 => return 'c60'
        case 61 => return 'c61'
        case 62 => return 'c62'
        case 63 => return 'c63'
        case 64 => return 'c64'
        case 65 => return 'c65'
        case 66 => return 'c66'
        case 67 => return 'c67'
        case 68 => return 'c68'
        case 69 => return 'c69'
        case 70 => return 'c70'
        case 71 => return 'c71'
        case 72 => return 'c72'
        case 73 => return 'c73'
        case 74 => return 'c74'
        case 75 => return 'c75'
        case 76 => return 'c76'
        case 77 => return 'c77'
        case 78 => return 'c78'
        case 79 => return 'c79'
        case 80 => return 'c80'
        case 81 => return 'c81'
        case 82 => return 'c82'
        case 83 => return 'c83'
        case 84 => return 'c84'
        case 85 => return 'c85'
        case 86 => return 'c86'
        case 87 => return 'c87'
        case 88 => return 'c88'
        case 89 => return 'c89'
        case 90 => return 'c90'
        case 91 => return 'c91'
        case 92 => return 'c92'
        case 93 => return 'c93'
        case 94 => return 'c94'
        case 95 => return 'c95'
        case 96 => return 'c96'
        case 97 => return 'c97'
        case 98 => return 'c98'
        case 99 => return 'c99'
        case 100 => return 'c100'
        case 101 => return 'c101'
        case 102 => return 'c102'
        case 103 => return 'c103'
        case 104 => return 'c104'
        case 105 => return 'c105'
        case 106 => return 'c106'
        case 107 => return 'c107'
        case 108 => return 'c108'
        case 109 => return 'c109'
        case 110 => return 'c110'
        case 111 => return 'c111'
        case 112 => return 'c112'
        case 113 => return 'c113'
        case 114 => return 'c114'
        case 115 => return 'c115'
        case 116 => return 'c116'
        case 117 => return 'c117'
        case 118 => return 'c118'
        case 119 => return 'c119'
        case 120 => return 'c120'
        case 121 => return 'c121'
        case 122 => return 'c122'
        case 123 => return 'c123'
        case 124 => return 'c124'
        case 125 => return 'c125'
        case 126 => return 'c126'
        case 127 => return 'c127'
        case 128 => return 'c128'
        case 129 => return 'c129'
        case 130 => return 'c130'
        case 131 => return 'c131'
        case 132 => return 'c132'
        case 133 => return 'c133'
        case 134 => return 'c134'
        case 135 => return 'c135'
        case 136 => return 'c136'
        case 137 => return 'c137'
        case 138 => return 'c138'
        case 139 => return 'c139'
        case 140 => return 'c140'
        case 141 => return 'c141'
        case 142 => return 'c142'
        case 143 => return 'c143'
        case 144 => return 'c144'
        case 145 => return 'c145'
        case 146 => return 'c146'
        case 147 => return 'c147'
        case 148 => return 'c148'
        case 149 => return 'c149'
        case 150 => return 'c150'
        case 151 => return 'c151'
        case 152 => return 'c152'
        case 153 => return 'c153'
        case 154 => return 'c154'
        case 155 => return 'c155'
        case 156 => return 'c156'
        case 157 => return 'c157'
        case 158 => return 'c158'
        case 159 => return 'c159'
        case 160 => return 'c160'
        case 161 => return 'c161'
        case 162 => return 'c162'
        case 163 => return 'c163'
        case 164 => return 'c164'
        case 165 => return 'c165'
        case 166 => return 'c166'
        case 167 => return 'c167'
        case 168 => return 'c168'
        case 169 => return 'c169'
        case 170 => return 'c170'
        case 171 => return 'c171'
        case 172 => return 'c172'
        case 173 => return 'c173'
        case 174 => return 'c174'
        case 175 => return 'c175'
        case 176 => return 'c176'
        case 177 => return 'c177'
        case 178 => return 'c178'
        case 179 => return 'c179'
        case 180 => return 'c180'
        case 181 => return 'c181'
        case 182 => return 'c182'
        case 183 => return 'c183'
        case 184 => return 'c184'
        case 185 => return 'c185'
        case 186 => return 'c186'
        case 187 => return 'c187'
        case 188 => return 'c188'
        case 189 => return 'c189'
        case 190 => return 'c190'
        case 191 => return 'c191'
        case 192 => return 'c192'
        case 193 => return 'c193'
        case 194 => return 'c194'
        case 195 => return 'c195'
        case 196 => return 'c196'
        case 197 => return 'c197'
        case 198 => return 'c198'
        case 199 => return 'c199'
        case 200 => return 'c200'
        case 201 => return 'c201'
        case 202 => return 'c202'
        case 203 => return 'c203'
        case 204 => return 'c204'
        case 205 => return 'c205'
        case 206 => return 'c206'
        case 207 => return 'c207'
        case 208 => return 'c208'
        case 209 => return 'c209'
        case 210 => return 'c210'
        case 211 => return 'c211'
        case 212 => return 'c212'
        case 213 => return 'c213'
        case 214 => return 'c214'
        case 215 => return 'c215'
        case 216 => return 'c216'
        case 217 => return 'c217'
        case 218 => return 'c218'
        case 219 => return 'c219'
        case 220 => return 'c220'
        case 221 => return 'c221'
        case 222 => return 'c222'
        case 223 => return 'c223'
        case 224 => return 'c224'
        case 225 => return 'c225'
        case 226 => return 'c226'
        case 227 => return 'c227'
        case 228 => return 'c228'
        case 229 => return 'c229'
        case 230 => return 'c230'
        case 231 => return 'c231'
        case 232 => return 'c232'
        case 233 => return 'c233'
        case 234 => return 'c234'
        case 235 => return 'c235'
        case 236 => return 'c236'
        case 237 => return 'c237'
        case 238 => return 'c238'
        case 239 => return 'c239'
        case 240 => return 'c240'
        case 241 => return 'c241'
        case 242 => return 'c242'
        case 243 => return 'c243'
        case 244 => return 'c244'
        case 245 => return 'c245'
        case 246 => return 'c246'
        case 247 => return 'c247'
        case 248 => return 'c248'
        case 249 => return 'c249'
        case 250 => return 'c250'
        case 251 => return 'c251'
        case 252 => return 'c252'
        case 253 => return 'c253'
        case 254 => return 'c254'
        case 255 => return 'c255'
        case 256 => return 'c256'
        case 257 => return 'c257'
        case 258 => return 'c258'
        case 259 => return 'c259'
        case 260 => return 'c260'
        case 261 => return 'c261'
        case 262 => return 'c262'
        case 263 => return 'c263'
        case 264 => return 'c264'
        case 265 => return 'c265'
        case 266 => return 'c266'
        case 267 => return 'c267'
        case 268 => return 'c268'
        case 269 => return 'c269'
        case 270 => return 'c270'
        case 271 => return 'c271'
        case 272 => return 'c272'
        case 273 => return 'c273'
        case 274 => return 'c274'
        case 275 => return 'c275'
        case 276 => return 'c276'
        case 277 => return 'c277'
        case 278 => return 'c278'
        case 279 => return 'c279'
        case 280 => return 'c280'
        case 281 => return 'c281'
        case 282 => return 'c282'
        case 283 => return 'c283'
        case 284 => return 'c284'
        case 285 => return 'c285'
        case 286 => return 'c286'
        case 287 => return 'c287'
        case 288 => return 'c288'
        case 289 => return 'c289'
        case 290 => return 'c290'
        case 291 => return 'c291'
        case 292 => return 'c292'
        case 293 => return 'c293'
        case 294 => return 'c294'
        case 295 => return 'c295'
        case 296 => return 'c296'
        case 297 => return 'c297'
        case 298 => return 'c298'
        case 299 => return 'c299'
        else => return 'none'

fn small(i int) -> bool:
    switch i:
        case 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65, 66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 81, 82, 83, 84, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95, 96, 97, 98, 99, 100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113, 114, 115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 125, 126, 127, 128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 141, 142, 143, 144, 145, 146, 147, 148, 149, 150, 151, 152, 153, 154, 155, 156, 157, 158, 159, 160, 161, 162, 163, 164, 165, 166, 167, 168, 169, 170, 171, 172, 173, 174, 175, 176, 177, 178, 179, 180, 181, 182, 183, 184, 185, 186, 187, 188, 189, 190, 191, 192, 193, 194, 195, 196, 197, 198, 199, 200, 201, 202, 203, 204, 205, 206, 207, 208, 209, 210, 211, 212, 213, 214, 215, 216, 217, 218, 219, 220, 221, 222, 223, 224, 225, 226, 227, 228, 229, 230, 231, 232, 233, 234, 235, 236, 237, 238, 239, 240, 241, 242, 243, 244, 245, 246, 247, 248, 249, 250, 251, 252, 253, 254, 255, 256, 257, 258, 259, 260, 261, 262, 263, 264, 265, 266, 267, 268, 269, 270, 271, 272, 273, 274, 275, 276, 277, 278, 279, 280, 281, 282, 283, 284, 285, 286, 287, 288, 289, 290, 291, 292, 293, 294, 295, 296, 297, 298, 299 => return true
        else => return false

t.eq(name(299), 'c299')
t.eq(name(300), 'none')
t.eq(small(298), true)
t.eq(small(300), false)
t.eq(str(E.v299), 'E.v299')

--cytest: pass
