<img src="docs/icon.png" width="112" alt="Icône de Cadran Agents">

# Cadran Agents

**Sessions et quotas de tes agents de code, au bord de l'écran.** · [English version](README.en.md)

Panneau natif macOS, collé au bord de l'écran (gauche, droite, ou en barre sous la barre des menus), qui montre d'un coup d'œil les sessions qui t'attendent et la consommation de tes forfaits d'agents de code : Codex (ChatGPT), Claude Code, Antigravity, Copilot, Cursor et Mistral Vibe.

[![Le film de présentation de Cadran Agents, en extraits](docs/promo.gif)](https://grafikid-lab.github.io/cadran-agents/?lang=fr#promo)

**[Voir le film de présentation](https://grafikid-lab.github.io/cadran-agents/?lang=fr#promo)** (44 s, avec le son). Où en sont tes forfaits, quelle session t'attend, où passent tes tokens : tout tient au bord de l'écran, et tu gardes les agents que tu as déjà.

- **Sessions** : un anneau compte celles qui t'attendent, arrêtées sur une question ou finies. Un clic dans la liste ouvre la session dans son logiciel.
- **Quotas** : un anneau par service, aux couleurs de la marque, avec un trait pour le temps écoulé. Au survol : fenêtres de 5 h et de la semaine, remise à zéro, coût de la semaine en équivalent API, et le jour où la semaine sera épuisée si ton rythme continue.
- **Activité** : un tableau de bord relie sessions, consommation (aujourd'hui, 7 jours, 30 jours) et quotas (5 h, 7 j), par service, projet et modèle.
- Un clic sur un anneau ouvre l'app du service. Le panneau se glisse le long du bord.
- Tout est lu en local ou par les CLI officielles ; l'app ne lit aucun jeton.

## En vidéo

Un sujet par film, une demi-minute chacun, avec le son.

<table>
<tr>
<td width="33%" valign="top">
<a href="https://grafikid-lab.github.io/cadran-agents/?lang=fr#sessions"><img src="docs/video/sessions.jpg" alt="Voir le film Sessions, 30 secondes"></a>

**[Sessions](https://grafikid-lab.github.io/cadran-agents/?lang=fr#sessions)** (30 s)

Un agent a fini, un autre t'attend : tu le vois, et un clic ouvre la bonne session.

</td>
<td width="33%" valign="top">
<a href="https://grafikid-lab.github.io/cadran-agents/?lang=fr#quotas"><img src="docs/video/quotas.jpg" alt="Voir le film Quotas, 26 secondes"></a>

**[Quotas](https://grafikid-lab.github.io/cadran-agents/?lang=fr#quotas)** (26 s)

Avant le trait blanc, tu as de la marge ; après, tu vas trop vite. Et quand un forfait est épuisé, l'app te dit lequel est encore libre.

</td>
<td width="33%" valign="top">
<a href="https://grafikid-lab.github.io/cadran-agents/?lang=fr#activite"><img src="docs/video/activite.jpg" alt="Voir le film Activité, 31 secondes"></a>

**[Activité](https://grafikid-lab.github.io/cadran-agents/?lang=fr#activite)** (31 s)

Où passent tes tokens, par service, par projet et par modèle. Puis ce qu'il te reste, le plus libre en premier.

</td>
</tr>
</table>

Musique des films : [« Nonstop »](https://incompetech.com/music/royalty-free/index.html?isrc=USUAN1600042) de Kevin MacLeod (incompetech.com), sous licence [Creative Commons Attribution 4.0](https://creativecommons.org/licenses/by/4.0/deed.fr). Montée à la durée de chaque film, jouée 1,6 % plus vite, bruitages ajoutés. La licence de l'app ne s'applique pas à cette musique.

## En images

Ici comme dans les films, les chiffres et les sessions montrés sont des exemples.

<table>
<tr>
<td width="40%"><img src="docs/panel-sessions.png" alt="La liste des sessions : bloquées, à lire, en travail, inactives"></td>
<td>

**Sessions : laquelle t'attend ?**

Bloquée, à lire, en travail : l'état de chaque agent change en direct. Un clic ouvre la bonne session dans la bonne app. La liste se filtre par logiciel, et une punaise garde l'essentiel en tête.

[En détail](#sessions-ouvertes)

</td>
</tr>
<tr>
<td><img src="docs/panel-claude.png" alt="Le panneau à droite de l'écran, bulle de Claude Code ouverte : fenêtre de 5 h et semaine, avec le trait du temps écoulé"></td>
<td>

**Quotas : il te reste combien ?**

Les 5 heures en cours, la semaine entière, et le trait blanc du temps qui passe : avant lui, tu as de la marge ; après lui, tu vas trop vite. Forfait épuisé ? La bulle nomme l'agent encore libre.

[En détail](#usage)

</td>
</tr>
</table>

**Activité : où passent tes tokens ?** En dollars, ce que le travail aurait coûté à l'API, par service, projet et modèle. En pour cent, chaque fenêtre de 5 h et chaque semaine, ce qui les a remplies, et la marge de chaque agent. [En détail](#le-tableau-de-bord-activité)

<p>
<img src="docs/activity.png" width="410" alt="Tableau de bord Activité, vue Consommation : coût par jour, service, projet et modèle">
<img src="docs/activity-quotas.png" width="410" alt="Tableau de bord Activité, vue Quotas : la semaine de chaque service face au temps écoulé">
</p>

<img src="docs/panel-top.png" width="824" alt="Le panneau en barre sous la barre des menus, bulle de Claude Code ouverte">

## Installer

Configuration requise : macOS 14 ou plus récent, Mac Apple silicon (M1 et suivants). En français ou en anglais, selon la langue de macOS (modifiable pour cette seule app dans Réglages Système > Général > Langue et région > Applications).

### Depuis la release (app compilée)
1. Télécharge `CadranAgents.zip` dans la [dernière release](../../releases/latest), décompresse-le et glisse `Cadran Agents.app` dans `/Applications`.
2. L'app n'est pas notariée par Apple : au premier lancement, macOS indique qu'elle provient d'un développeur non identifié. Pour l'autoriser, ouvre **Réglages Système > Confidentialité et sécurité** et clique **Ouvrir quand même**, ou lance une fois dans le Terminal :
   ```
   xattr -dr com.apple.quarantine "/Applications/Cadran Agents.app"
   ```

### Depuis le code
```
./build-app.sh            # produit build/Cadran Agents.app
open "build/Cadran Agents.app"
./build-app.sh install    # copie dans /Applications (requis pour « ouvrir à l'ouverture de session »)
```
Seuls les Command Line Tools sont nécessaires (`xcode-select --install`), compilation directe par `swiftc`.

## Brancher chaque service
Au premier lancement, l'app affiche seulement les services trouvés sur ce Mac et ouvre une page d'accueil : services, bord de l'écran, ouverture à la connexion (à revoir depuis Réglages > Général). Une mise à jour ne change jamais les services déjà choisis.

Un service sans quota lisible dit quoi faire : « Installer » ouvre la page officielle de la commande, « Connecter » copie la commande de connexion à coller dans le Terminal (l'app ne la lance jamais). Les commandes sont cherchées aux mêmes endroits pour tous les services ; « Indiquer où il est… », dans les réglages, règle les installations particulières.

- **Codex** : CLI `codex` installée et connectée. L'app lui demande ses limites (`codex app-server`, méthode `account/rateLimits/read`) ; à défaut, elle lit le dernier relevé des sessions de `~/.codex`.
- **Claude Code** : CLI `claude` installée et connectée. L'app lui demande ses limites, les mêmes chiffres que `/usage`, par sa requête de contrôle `get_usage`, sans outil, sans MCP, sans hook et sans message au modèle. À défaut : l'historique de l'app Claude (icône de barre des menus active), puis `~/.claude/quota.log` si tu utilises le script [`scripts/claude-quota-statusline.sh`](scripts/claude-quota-statusline.sh), devenu facultatif. Si ce fichier existe, même vide, l'app y ajoute ses relevés lus en direct : dès qu'un chiffre bouge de deux points, sinon une fois par quart d'heure. Un script peut ainsi y lire le quota du moment sans session de terminal. Fichier absent : l'app ne le crée pas.
- **Antigravity** : CLI `agy` installée et connectée.
- **Copilot** : CLI GitHub `gh` connectée (`gh auth login`) sur le compte qui a l'abonnement.
- **Cursor** : forfait et coût sur 7 jours ; Cursor n'enregistre pas ses limites sur le Mac.
- **Vibe** (Mistral) : app Vibe ou CLI `vibe` connectés. Forfait et tokens sur 7 jours ; le budget du forfait n'est connu que de l'app Vibe, par la connexion au compte Mistral, et n'est donc pas affiché.

Un service sans pourcentage lisible (Cursor, Vibe, ou Claude Code et Codex connectés par clé API, en paiement à l'usage) garde un anneau en pointillé fin : sous l'anneau et dans la bulle, sa consommation de la semaine (coût en équivalent API, sinon tokens) remplace les fenêtres.

Chaque service se retire (« − ») et s'ajoute (« + ») dans les réglages. Ses sessions restent listées. Sans aucun anneau, le panneau ne montre que les sessions.

Les quotas se lisent à un rythme propre à chaque service (« Automatique ») ou toutes les 10 minutes (« Économe ») ; les réglages donnent l'âge réel de chaque chiffre.

## Sources
| Service | Source | Fenêtres |
|---|---|---|
| Codex | `codex app-server` (`account/rateLimits/read`), au plus toutes les 3 min ; sinon `~/.codex/sessions` | 5 h, 7 j |
| Claude Code | `claude` (requête `get_usage`), au plus toutes les 3 min ; sinon historique de l'app Claude, puis `~/.claude/quota.log` | 5 h, 7 j, 7 j Fable (si le forfait en a un) |
| Antigravity | `agy usage --json` (CLI antigravity-cli) | 5 h, 7 j par groupe de modèles ; la bulle rappelle en pied l'autre groupe |
| Copilot | `gh api /copilot_internal/user` (compte connecté à `gh`), au plus toutes les 5 min (10 en « Économe ») | quota du mois : crédits IA, ou requêtes premium sur un forfait annuel pris avant juin 2026 |
| Cursor | forfait : clé `cursorAuth/stripeMembershipType` de `state.vscdb` (lecture seule) | aucune : limites non enregistrées sur le Mac |
| Vibe | forfait : champs `plan_name` et `plan_type` de `~/.vibe/whoami_cache.json` ; tokens : réponses du modèle dans les journaux de `~/.vibe/logs/session/unified` | aucune : budget connu du seul serveur Mistral ; clé API : limites de débit seulement |

Aucun jeton n'est lu par l'app : `claude` et `codex` utilisent leur propre connexion, et un échec espace les tentatives (jusqu'à 30 min). Une fenêtre dont l'heure de remise à zéro est passée s'affiche à 0 % avec « remis à zéro ».

Copilot : si GitHub renvoie des chiffres qui se contredisent, l'app le dit au lieu d'afficher un pourcentage.

Un échec garde le dernier relevé. Passé 10 min (15 min pour Copilot, ou trois lectures si tu les as espacées), il est marqué ancien : arc hachuré, âge à côté du chiffre, et dans la bulle la cause, l'heure du prochain essai et « Réessayer ». Un relevé ancien perd ses fenêtres remises à zéro depuis ; s'il n'en reste aucune, l'anneau affiche `—`.

Quota épuisé : anneau complet, glyphe éteint, et le temps avant le retour remplace le pourcentage. La pastille au pied de la colonne passe tous les anneaux de 5 h à 7 j, et inversement. Anneau réglé sur 5 h, une semaine épuisée l'emporte : semaine à 100 % et 5 h à 20 %, l'anneau montre la semaine. Une semaine qui sera épuisée avant sa remise à zéro est signalée par un point à côté du chiffre, et la bulle dit pour quel jour. Un service sans la fenêtre du réglage le dit à côté du chiffre (« 7 j », « mois »). Réglé sur 7 j, l'anneau garde la semaine même quand les 5 h sont épuisées ; le même point le signale. Claude Code : le quota hebdomadaire propre à Fable s'ajoute dans la bulle, et le point s'affiche aussi quand il est épuisé. Il vient d'un format que Claude Code ne documente pas : s'il change, la colonne disparaît sans toucher au reste. Le forfait n'est affiché que s'il est lu sur la machine. Connectés par clé API, Claude Code et Codex passent directement en « paiement à l'usage », sans reprendre d'anciens relevés de forfait.

## Coût de la semaine (équivalent API)
Estimation des tokens consommés depuis le début de la fenêtre hebdomadaire (remise à zéro moins 7 jours), au tarif API public. Le forfait ne facture pas ce montant ; il indique ce que la même consommation coûterait à l'API.
- Claude Code : messages assistant de `~/.claude/projects/**/*.jsonl`, dédoublonnés par id ; entrée, sortie, lecture cache, écriture cache 5 min et 1 h. Tarifs : page des prix de l'API Anthropic (Fable 5.2 8/40 $, Fable 5.1 et 5 10/50 $, Opus 5.6 et 5.5 4/20 $, Opus 5 5/25 $, Sonnet 5.6, 5.5 et 5 2/10 $, Haiku 5.5 0,10/0,50 $ par MTok, et les modèles 4.x).
- Codex : écarts entre événements `token_count` cumulés, au modèle du `turn_context` ; un fil repris ou un sous-agent recopie l'historique de son parent, compté une seule fois. Tarifs : developers.openai.com/api/docs/pricing (gpt-6-astra 10/50 $, cache 1 $ ; gpt-6.3-astra 8/40 $, cache 0,40 $ ; gpt-6.2-sol 2/10 $, cache 0,10 $ ; gpt-5.6-luna 0,20/1,20 $, cache 0,02 $). `codex-auto-review` n'a pas de tarif public : non compté, la bulle affiche « partiel ».
- Cursor : réponses de `~/.cursor/projects/*/agent-transcripts` qui notent leurs tokens et leur date, regroupées par identifiant, sur les 7 derniers jours. Les modèles maison de Cursor (Composer) n'ont pas de tarif public : non comptés, « partiel ».
- Antigravity : générations des bases `~/.gemini/antigravity-cli/conversations/*.db` (CLI `agy`) et `~/.gemini/antigravity/conversations/*.db` (éditeur), ouvertes en lecture seule. Le format est interne à Google et non documenté ; les champs lus (entrée, sortie réflexion comprise, lecture cache, modèle, date) ont été recoupés avec `agy -p --output-format json`. Si la plupart des générations deviennent illisibles, la bulle affiche « tarif inconnu » plutôt qu'un chiffre faux. Tarifs : ai.google.dev/gemini-api/docs/pricing (Gemini 4 Neon 3/15 $, cache 0,15 $ ; Carbon 4/20 $, cache 0,20 $ ; Hydrogen 1,50/7,50 $, cache 0,075 $).
- Copilot : aucun compteur de tokens lisible en local, pas d'estimation.
- Vibe : tokens seulement, sur les 7 derniers jours (sessions archivées et sous-agents compris) ; total de chaque session commencée dans la période ; pour une session plus ancienne, Vibe ne datant pas chaque réponse, les segments de journal écrits dans la période. Le modèle choisi dans Vibe varie et n'a pas toujours de tarif public : pas de coût.

### Le tableau de bord Activité
Un clic sur le coût, dans la bulle, ouvre **Réglages > Activité** sur ce service et sa semaine de quota : le total est celui de la bulle. La page relie sessions, consommation et modèles ; chaque clic filtre tout le reste, et les filtres se croisent.

Deux questions, deux groupes de périodes :

- **Consommation** (aujourd'hui, 7 jours, 30 jours) : ce que le travail aurait coûté au tarif API, en barres empilées par service. Les 30 jours sont lus à la demande.
- **Quotas** (5 h, 7 j) : où en est chaque limite, en pour cent, une piste par quota sur le même calendrier. Des limites différentes ne s'additionnent pas, elles se comparent au même instant.
  - **5 h** : une barre par fenêtre, haute de ce qu'elle a atteint ; combien de fois pleine, et combien d'heures d'attente.
  - **7 j** : par jour, ce que chacun a consommé et, d'un trait blanc, le temps déjà passé ; par semaine, les huit dernières. On remonte plus loin avec les chevrons.
  - Survoler lit toutes les pistes au même moment. Cliquer une fenêtre, même passée, montre les sessions, projets et modèles qui l'ont remplie.
  - **Marge restante** : les quotas de la semaine, du plus libre au plus entamé, avec le temps pour s'en servir. Un service bloqué passe à la fin.

Un service ne dit pas ce que chaque réponse prend sur son quota : la page donne chaque hausse relevée aux réponses faites à ce moment-là, selon leur coût. C'est une estimation. Une hausse sans aucune réponse sur ce Mac est comptée « Sans trace ici » (web, téléphone, autre ordinateur).

L'historique des quotas est gardé 100 jours sur ce Mac, dans `~/Library/Application Support/CadranAgents/quotas.tsv` : des pourcentages et des dates, rien d'autre. Au premier lancement il est complété avec ce que Codex note dans ses journaux et, s'il existe, avec `~/.claude/quota.log`. Antigravity, Cursor et Copilot ne notent rien : leur suivi commence à ce lancement, et la piste le dit.

La page montre aussi :

- **Sessions** : les ouvertes, celles qui t'attendent d'abord, ou toutes celles de la période, à trier par état, contexte ou coût. Le bouton au bout de la ligne ouvre la session là où elle tourne. Fermée, il la rouvre dans son app (Claude, Codex), ouvre seulement l'app pour l'éditeur Antigravity, ou copie la commande qui la reprend (`claude --resume`, `codex resume`, `agy --conversation`), dossier compris. Pas de reprise si son dossier n'existe plus, ni pour Cursor.
- **Contexte** : taille de la conversation à sa dernière réponse. Le pourcentage n'apparaît que pour Codex, seul à noter la taille maximale.
- **D'où vient le coût** : contexte relu, mis en cache, entrée, sortie.
- **Modèles** : coût total, coût moyen d'une réponse, et le même travail au tarif d'un autre modèle, à tokens égaux.
- **Projets** : le dossier où chaque session a commencé. Les copies de travail Git comptent avec leur dépôt, les sous-agents avec la session qui les a lancés.

La consommation vient des journaux déjà lus pour le coût. Page ouverte, l'app lit en plus les titres des fils Codex et des conversations Antigravity, et les fiches de l'app Claude (identifiants et archivage seulement) pour savoir rouvrir une session ; elle relit alors l'état des sessions toutes les 5 s et la suite des journaux toutes les minutes. Page fermée ou recouverte, rien de tout cela. « Masquer les noms et les dossiers » s'y applique. Les services retirés du panneau, Copilot et Vibe n'y figurent pas, et la page le dit.

Les tarifs sont dans [`Resources/prices.json`](Resources/prices.json) (dollars par million de tokens, plus des alias de noms de modèles). L'app livre sa copie et, si « Garder les prix à jour » est actif, télécharge une fois par jour la version publiée ici pour chiffrer les nouveaux modèles sans attendre une version de l'app. Une liste invalide est ignorée. Pour ajouter un modèle : modifier ce fichier, changer `updated`, pousser.

## Sessions ouvertes
Un anneau en tête de colonne, découpé en une part par session ouverte, compte au centre les sessions qui **t'attendent**. D'abord les **bloquées** (carré corail) : arrêtées sur une permission ou une question, ou dont la réponse finit par une question. Sans bloquée, celles **à lire** (orange) : elles ont fini leur tour depuis moins de 12 h et n'ont pas été ouvertes depuis la liste ; ce choix est gardé d'un lancement à l'autre. Parts corail : bloquée ; orange : à lire ; turquoise : au travail ; grises : inactives. La liste est groupée : bloquées (toujours en tête, même devant une session épinglée), épinglées, à lire, en travail, inactives. Panneau rentré, un repère reste visible tant qu'une session t'attend : orange, ou corail, plus long et plus épais si l'une est bloquée. Une session bloquée reste dans la liste même si le filtre masque son logiciel ; si le filtre masque des sessions à lire, une ligne en pied de liste le dit et les réaffiche d'un clic. Souris dans la liste, l'ordre ne bouge pas : il se met à jour quand elle en sort, ou après dix secondes sans mouvement. Au survol, la liste montre chaque session avec sa marque d'état (carré corail : bloquée, disque orange : à lire, turquoise : travaille, cercle vide : inactive), son nom, son dossier et le service. Chaque ligne commence par le logiciel (harness) où tourne la session, reconnu à ses processus parents, puis l'agent s'il diffère (« PhpStorm Air · Claude Code · dossier ») ; un clic l'y ouvre :

| Logiciel | Un clic ouvre |
|---|---|
| Claude Code (app Claude), Codex (app ChatGPT) | la session (`claude://code/continue`, `codex://threads/…`) ; un fil Codex lancé dans un terminal fermé depuis se rouvre aussi dans l'app Codex |
| PhpStorm Air (et les autres IDE JetBrains) | la fenêtre du projet (Air n'offre aucun lien vers l'onglet d'une session) |
| herdr | le volet de l'agent (`herdr agent focus`), puis le terminal qui affiche herdr ; si aucune fenêtre n'affiche herdr, il est rouvert dans le dernier terminal où il tournait (Ghostty ou Terminal) |
| Terminal, iTerm2 | l'onglet de la session (macOS demande une fois l'autorisation de piloter l'app) |
| WezTerm | le volet de la session, retrouvé par son tty (`wezterm cli list`, puis `wezterm cli activate-pane`) |
| Ghostty | le terminal dont le dossier courant est celui de la session (Ghostty ne donne pas le tty) ; si plusieurs terminaux sont dans ce dossier, l'app seulement, pour ne pas montrer le mauvais |
| Terminal d'un éditeur (PhpStorm, VS Code, Cursor, Zed) | la fenêtre du projet |
| Extension Claude Code ou Codex dans VS Code, Cursor, Windsurf, VSCodium | la fenêtre du projet, puis la conversation par le lien de l'extension (Codex : route lue dans le code de l'extension, non documentée ; au pire seule la fenêtre s'ouvre) |
| Copilot dans VS Code | la session, par le lien de VS Code 1.148 et plus (`vscode://file/<dossier>?copilotCliSession=<id>`) ; dans un autre éditeur, la fenêtre du projet |
| Antigravity (éditeur) | l'app |
| Vibe (app) | la session (`lechat://code/<id>`) ; une session du CLI `vibe` est listée tant que le CLI tourne, et s'ouvre comme une session de terminal |
| opencode (app) | la session (`opencode://session/<id>`) ; une session du TUI `opencode` s'ouvre comme une session de terminal |
| Hermes (app) | la session (`hermes://open/<id>`) ; une session du CLI `hermes` s'ouvre comme une session de terminal |
| Autre app (Warp…) | l'app |

Ouvrir une session qui t'attend la fait passer en inactive, seulement si l'ouverture a réussi. Sinon la raison s'affiche dans sa ligne pendant 2 min (« onglet introuvable », « Terminal : accès refusé » avec un lien vers le réglage de macOS) et elle reste signalée. Un lien accepté par macOS compte comme réussi : l'app visée ne dit pas si elle a trouvé la session. Lue directement dans son logiciel, elle reste orange : le module ne voit pas ce que l'app affiche. Un clic sur sa pastille orange la marque vue sans l'ouvrir. Une session bloquée, elle, reste signalée une fois ouverte, jusqu'à ta réponse ; si sa question est écrite en fin de réponse, un clic sur son carré corail l'ignore, et elle s'éteint seule après 12 h. Un `claude -p` lancé par un script (outil maison, tâche planifiée) s'affiche en « tâche de fond » sous le nom du script, et s'ouvre comme la session Claude qui l'a lancé (sa conversation, son volet herdr, son projet Air), à défaut dans le logiciel d'où part le script ; il n'est jamais en attente et quitte la liste quand il a fini. Un clic sur l'anneau des sessions épingle la liste ouverte. Une punaise garde une session en tête ; « + N autres » déplie la liste, avec défilement, jusqu'au maximum choisi dans les réglages (20 par défaut, nombre libre). Un clic sur le titre d'un groupe (Bloquées, Épinglées, À lire, En travail, Inactives) le replie : il ne garde que son nombre, et ce choix est gardé. Réglages : seulement les sessions en travail et en attente, et durée pendant laquelle une session inactive reste listée (2 h à 3 jours). En tête de liste, une pastille par logiciel filtre les sessions : un clic masque ou réaffiche celles de ce logiciel, et le choix est gardé ; elle ne compte que les sessions que la liste peut montrer selon ces réglages ; au-delà de cinq logiciels, un menu « Logiciels : 6 sur 8 » les remplace. Tous les agents reconnus sont suivis d'office, sans case à cocher. Réglages, zone Sessions : « Règles personnelles » ouvre `~/Library/Application Support/CadranAgents/hosts.json`, où chacun nomme un logiciel non reconnu et dit comment l'ouvrir :

```json
{ "hosts": [
  { "match": "wezterm", "name": "WezTerm" },
  { "match": "dev.zed.Zed", "name": "Zed", "open": "folder" },
  { "match": "com.exemple.monapp", "name": "Mon app", "open": "monapp://open?path={folder}" }
] }
```

`match` se cherche dans le chemin des processus parents ou l'identifiant de leur app ; `open` vaut `app` (défaut), `folder`, `none`, ou un lien avec `{folder}`, `{session}`, `{name}`. Jamais de commande shell, ni de lien `file:`.

Sources, lues en local et en lecture seule (formats internes, non documentés) :
- Claude Code (CLI, app Claude, éditeurs) : fiches `~/.claude/sessions/<pid>.json` des processus en vie (nom, dossier, état `busy` ou `idle`) ; journal `~/.claude/projects/*/<id>.jsonl` de celles qui ont fini leur tour, pour la question écrite.
- Codex : fils récents de `~/.codex/state_5.sqlite` (hors `codex exec` et sous-agents), état tiré du dernier `task_started`, `task_complete` ou `turn_aborted` du journal du fil.
- Antigravity : conversation la plus récente du dossier de chaque `agy` interactif en cours, et conversations de l'éditeur s'il est ouvert ; au travail si sa base a été écrite dans la dernière minute ; dernière étape de la base pour la question écrite.
- opencode et Hermes, agents sans forfait (aucun anneau) :
  - opencode : sessions principales récentes de `~/.local/share/opencode/opencode.db` (table `session_v2`), listées si un `opencode` interactif tourne dans leur dossier ou si l'app est ouverte ; état par `time_busy`, `time_idle` et `time_viewed` (une version sans `time_busy` ne montre que « au travail » ou « inactive »). Le format change souvent : une table absente donne une liste vide.
  - Hermes : sessions tenues par un processus en vie dans `~/.hermes/runtime/active_sessions.json` (CLI, TUI, app ; pas les messageries) ; nom, dossier et dates dans `~/.hermes/state.db`, tour en cours par `session_turn_leases`. `auth.json` et la configuration ne sont jamais lus.
- Copilot (CLI, VS Code, app) : dossiers `~/.copilot/session-state/<id>/` tenus par un processus en vie (verrou `inuse.<pid>.lock`) ; nom, dossier et client dans `workspace.yaml`, état par le dernier événement de tour d'`events.jsonl`. La configuration et les clés de `~/.copilot` ne sont jamais lues.

Question écrite (Claude Code, Codex, Antigravity) : l'agent a fini son tour, mais la dernière ligne de sa réponse finit par « ? ». L'app ne garde ni ne montre ce texte. Une question suivie d'une autre phrase n'est pas reconnue, et la session reste « à lire ».

État exact quand l'hôte le donne : herdr (`herdr agent list`, dont « permission » quand l'agent attend une autorisation). Claude Code l'enregistre aussi : une session bloquée affiche « permission », « question », « dialogue » ou « réponse », et reste en corail tant qu'elle attend, même ouverte. Ailleurs, cet état n'est pas lu ; une telle session apparaît « au travail » (Codex : inactive après 15 min sans écriture). Les sessions cloud ne sont pas sur le Mac. Réglage « Masquer les noms et les dossiers » pour les partages d'écran.

## Usage
- Survol d'un anneau : bulle de détail (5 h, semaine, coût de la semaine). Le trait blanc, sur l'anneau comme sur les barres, marque le temps écoulé dans la fenêtre : couleur arrêtée avant lui, il te reste de la marge ; au-delà, tu consommes plus vite que le temps ne passe. Pas de trait sur un relevé ancien ou épuisé.
- « À ce rythme, épuisé vers jeudi » : la semaine ne tiendra pas jusqu'à sa remise à zéro si tu continues ainsi (le coût passe alors dans le pied de la bulle). C'est une projection en ligne droite, annoncée après 15 % de la fenêtre et à partir de 110 % projetés. Rejouée sur 13 semaines de relevés Claude et Codex, elle a annoncé les deux semaines épuisées 20 h et 23 h avant, avec une fausse alerte de 2 h ; le jour annoncé, lui, peut se tromper de deux jours. Rien sur les 5 h : l'usage y va trop par à-coups pour que la projection soit fiable.
- Quota épuisé : la bulle nomme le service affiché qui a le plus de marge (« Encore libre : Codex 58 % »), s'il lui reste au moins 20 %.
- Clic droit sur le panneau : ouvrir le service visé, relire son quota, le retirer, tout actualiser, masquer le panneau, réglages. L'icône de la barre des menus donne les mêmes chiffres en texte, une ligne par service, et fait revenir un panneau masqué. Il revient aussi à chaque ouverture de l'app.
- Glisser le noir du panneau vers le haut ou le bas : déplace le panneau le long du bord (la bulle ouverte suit ; position gardée). En haut, la barre se glisse de gauche à droite ; sa bulle et la liste des sessions descendent sous l'anneau, et rentrée elle ne laisse qu'une bande de repères sous la barre des menus (sous l'encoche si la barre des menus est masquée).
- Clic sur un anneau, sur le nom du service ou sur l'icône à côté : ouvre l'app associée (ChatGPT, Claude, Antigravity, github.com/settings/copilot, Cursor par défaut ; modifiable dans les réglages). Si l'app est introuvable, un panneau propose d'en choisir une autre.
- Au clavier : choisis un raccourci dans Réglages > Panneau (aucun par défaut), ou prends « Parcourir au clavier » dans le menu de la barre des menus. La liste s'ouvre sur la première session bloquée, sinon à lire ; une nouvelle pression passe à la suivante. Flèches pour choisir, Entrée pour ouvrir, Espace pour marquer vue, ignorer une question écrite ou relire un quota, P pour épingler, Tab entre les sessions et les quotas, Échap pour fermer. Le panneau ne prend jamais le clavier au survol, et l'app en cours reste devant.
- VoiceOver : chaque anneau dit sa fenêtre, son quota et son retour, avec les actions « Afficher le détail » et « Actualiser » ; chaque session dit son état, son logiciel et son dossier. « Augmenter le contraste » entoure le panneau d'un filet et éclaircit les textes ; « Différencier sans couleur » donne une forme à chaque état ; « Réduire les animations » est respecté.
- Quand la souris est ailleurs, le panneau reste « Complet », devient « Étroit » (petits anneaux et chiffres, 40 pt de large) ou « Rentré » (un trait par service, rempli par crans selon le quota). Il revient entier quand la souris s'y arrête ; un double-clic sur la bande du bord passe de « Complet » au dernier repos choisi.
- « Masquer pendant une app en plein écran » retire le panneau de ces bureaux ; le raccourci clavier l'y appelle quand même. Pour savoir quel bureau est actif, l'app interroge une fonction privée de macOS.
- Notifications, coupées d'office (Réglages > Alertes) : une session bloquée depuis 10 s, un quota épuisé qui revient, et au choix un quota qui dépasse 80 % ou 95 %. Une seule alerte par situation, sans son ; un clic ouvre la session ou le détail du service. macOS les accepte seulement si l'app est dans un dossier Applications.
- Roue dentée ou icône de la barre de menus : réglages, en six zones dans une colonne noire. **Activité**, la première, qui s'ouvre d'office : le tableau de bord des sessions, de leur consommation et de leurs modèles. **Services** : services affichés (un clic sur une ligne déplie sa couleur, l'app ouverte par un clic et le groupe Antigravity), ce que montre l'anneau, rythme de lecture. **Sessions** : liste des sessions, règles personnelles. **Panneau** : écran miniature où cliquer un bord (gauche, haut ou droite) ou glisser le panneau, choix de l'écran si le Mac en a plusieurs, taille, repos, plein écran, raccourci clavier. **Alertes** : notifications de macOS. **Général** : ouverture à la connexion, mises à jour, liste des prix, apparence par défaut, accueil. Un « ? » ouvre l'explication d'un réglage.
- `CadranAgents --update` : cherche et installe la dernière version publiée.
- `CadranAgents --icon <dossier>` : redessine l'icône en PNG (16 à 1024 px) ; `iconutil` en fait `Resources/AppIcon.icns`.
- `CadranAgents --limits` : affiche dans le Terminal les quotas de Claude Code et de Codex lus en direct, et les coûts estimés sur 7 jours. `CadranAgents --sessions` : les sessions que l'app voit, leur état et ce qu'un clic ouvrirait. Utiles pour comprendre un écart.
- `CadranAgents --promo <sortie.mp4>` : rend une courte vidéo du panneau (24 s, valeurs de démonstration, ffmpeg requis). Les films de `docs/video/` sont montés à part.
- `CadranAgents --snapshot <dossier>` : rend le panneau et les réglages en PNG (vérification sans permission d'écran). Avec `CADRAN_SNAPSHOT_REEL=1`, ajoute dans `<dossier>/reel` des scènes du panneau avec des valeurs de démonstration et des sessions d'exemple.

## Mises à jour

Réglages, zone Général, section « Mises à jour » : version installée, recherche automatique (une fois par jour, désactivable) et bouton « Rechercher ». Quand une version plus récente est publiée, le bouton « Mettre à jour et relancer » apparaît, et le menu de la barre l'annonce.

L'installation ne se fait que sur clic. L'app lit la dernière release de ce dépôt sur l'API GitHub, télécharge `CadranAgents.zip` et `CadranAgents.zip.sha256`, refuse l'archive si l'empreinte ne correspond pas, vérifie l'identifiant du paquet, la version et la signature, remplace l'app à son emplacement puis la relance. Les réglages sont conservés. Connexions réseau de l'app elle-même : ces requêtes à GitHub et la liste des prix. Les limites passent par `claude`, `codex`, `agy` et `gh`, avec leurs propres connexions.

En ligne de commande : `CadranAgents --update`.

Textes : la clé est le texte français du code, la traduction anglaise est dans `Resources/en.lproj/Localizable.strings`. Avant de publier, `./scripts/textes.sh` liste ceux qui manquent.

Avec un compte développeur Apple (payant), l'app peut être signée et notariée : plus de blocage au premier lancement. Une fois : `xcrun notarytool store-credentials <profil>`. Puis, à la place de `./build-app.sh zip` :

```bash
SIGN_IDENTITY="Developer ID Application: Nom (EQUIPE)" NOTARY_PROFILE=<profil> ./build-app.sh notarize
```

Publier une version : changer `VERSION`, puis

```bash
./build-app.sh zip
gh release create v$(cat VERSION) build/CadranAgents.zip build/CadranAgents.zip.sha256
```

## Limites connues
- Copilot passe par une API interne de GitHub (`copilot_internal`), qui peut changer sans préavis.
- Le curseur main pendant le glisser utilise une fonction privée de macOS (`CGSSetConnectionProperty`) ; si elle disparaît, la flèche reste affichée.
- Les noms et les logos des services appartiennent à leurs propriétaires et servent seulement à les désigner ; ce projet n'est affilié à aucun d'eux.

## Licence

Gratuit, avec un code source que tout le monde peut lire. Licence [PolyForm Shield 1.0.0](LICENSE.md) :

- **Permis** : utiliser l'app, y compris au travail, lire le code, le modifier et le partager.
- **Interdit** : s'en servir pour fournir un produit concurrent, payant ou gratuit, seul ou intégré à un autre.

Ce résumé ne remplace pas le texte de la licence. Ce n'est pas une licence « open source » au sens strict, qui obligerait à autoriser la revente. Pour un autre usage, ouvre une [issue](../../issues).
