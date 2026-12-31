import 'dart:math';

class AutoFillDraft {
  const AutoFillDraft({
    required this.exceptionText,
    required this.effectText,
  });

  final String exceptionText;
  final String effectText;
}

/// Next-Generation Dynamic Natural Academic Compliance Auto-Fill Engine
/// Unified with JC-Best Compliance Web & Compliance Android.
/// - 100% Teacher-Centric for all Academic categories (ACA1–ACA30)
/// - Anti-repetition memory per category so consecutive taps always generate
///   genuinely fresh, natural, professional observations & impact statements
/// - Context-aware weaving of teacher name, class, and subject
class ComplianceAutoFill {
  ComplianceAutoFill._();

  static final Random _rng = Random();
  static final Map<String, List<int>> _recentHistory = {};

  static String _pickFresh(String key, List<String> items) {
    if (items.isEmpty) return '';
    if (items.length == 1) return items.first;
    final recent = _recentHistory.putIfAbsent(key, () => <int>[]);
    final maxMem = min(items.length - 1, 3);
    final candidates = <int>[
      for (var i = 0; i < items.length; i++)
        if (!recent.contains(i)) i,
    ];
    final pool =
        candidates.isNotEmpty ? candidates : List<int>.generate(items.length, (i) => i);
    final chosen = pool[_rng.nextInt(pool.length)];
    recent.add(chosen);
    while (recent.length > maxMem) {
      recent.removeAt(0);
    }
    return items[chosen];
  }

  static String _clean(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

  static String _capFirst(String s) =>
      s.isEmpty ? '' : '${s[0].toUpperCase()}${s.substring(1)}';

  static String _ensurePeriod(String s) {
    final t = _clean(s);
    if (t.isEmpty) return '';
    return RegExp(r'[.!?]$').hasMatch(t) ? t : '$t.';
  }

  static const _commonLeadWords = {
    'The', 'A', 'An', 'Although', 'Noticeable', 'Delayed', 'Poor', 'Weak',
    'Low', 'Substandard', 'Review', 'Spot', 'Routine', 'Board', 'Whiteboard',
    'Notebook', 'Non-compliance', 'Non-compliant', 'Scheme', 'Syllabus',
    'Instructional', 'Active', 'Passive', 'Lateness', 'Unexcused', 'Neglected',
    'Insufficient', 'Quality', 'Professional', 'Diverted', 'Lapses', 'Corporal',
    'Behaviour', 'Direct',
  };

  static String _compose(String body) {
    final b = _clean(body);
    if (b.isEmpty) return '';
    final lead = _pickFresh('lead:academic', const [
      'During routine academic compliance rounds,',
      'Upon spot classroom monitoring,',
      'During scheduled instructional inspection,',
      'While conducting quality assurance walkthroughs,',
      'During active period supervision,',
      '',
    ]);
    if (lead.isEmpty) return _ensurePeriod(_capFirst(b));
    final firstWord = b.split(RegExp(r'\s+')).first;
    final preserveCase = RegExp(r'^[A-Z0-9]{2,}').hasMatch(firstWord) ||
        RegExp(r'^(Mr\.?|Mrs\.?|Ms\.?|Dr\.?|Miss|Basic|JSS|SSS|SS|KG|Nursery)',
                caseSensitive: false)
            .hasMatch(firstWord) ||
        (RegExp(r'^[A-Z][a-z]+$').hasMatch(firstWord) &&
            !_commonLeadWords.contains(firstWord));
    final adjusted = preserveCase
        ? b
        : '${b[0].toLowerCase()}${b.substring(1)}';
    return _ensurePeriod('$lead $adjusted');
  }

  static AutoFillDraft _pair(String key, List<String> exs, List<String> efs) {
    return AutoFillDraft(
      exceptionText: _compose(_pickFresh('ex:$key', exs)),
      effectText: _ensurePeriod(_capFirst(_pickFresh('ef:$key', efs))),
    );
  }

  static AutoFillDraft generateAcademic({
    required String checkId,
    required String checkName,
    String teacherName = '',
    String className = '',
    String subjectName = '',
  }) {
    if (checkId.toLowerCase() == 'none-listed') {
      return const AutoFillDraft(exceptionText: '', effectText: '');
    }

    final normId = _clean(checkId).toUpperCase();
    final qCheck = _clean(checkName.isNotEmpty ? checkName : checkId).toLowerCase();

    final teacher =
        _clean(teacherName).isNotEmpty ? _clean(teacherName) : 'the assigned teacher';
    final cleanCls = _clean(className);
    final hasClass =
        cleanCls.isNotEmpty && cleanCls.toLowerCase() != 'none';
    final inCls = hasClass ? ' in $cleanCls' : '';
    final ofCls = hasClass ? ' of $cleanCls' : '';
    final clsOrRoom = hasClass ? cleanCls : 'the assigned classroom';

    final cleanSubj = _clean(subjectName);
    final hasSubj =
        cleanSubj.isNotEmpty && cleanSubj.toLowerCase() != 'general';
    final subj = hasSubj ? cleanSubj : 'the scheduled subject';
    final subjPeriod = hasSubj ? '$cleanSubj lesson' : 'scheduled lesson';
    final forSubj = hasSubj ? ' for $cleanSubj' : '';

    final key = _resolveKey(normId, qCheck);

    return switch (key) {
      'ACA1' => _pair(
          'ACA1',
          [
            '$teacher exhibited unprofessional conduct unbefitting of an educator during the $subjPeriod$inCls',
            'behaviour below expected professional teaching ethics was observed from $teacher$inCls ($subj)',
            '$teacher acted in an unprofessional manner while interacting with learners during $subj$inCls',
            '$teacher demonstrated poor professional decorum while on instructional duty$inCls for $subj',
          ],
          [
            'Erodes student respect, weakens classroom trust, and tarnishes institutional professionalism.',
            'Sets an unsuitable behavioural example for learners and undermines school staff ethics.',
            'Creates tension in the classroom atmosphere and impairs healthy teacher-student engagement.',
            'Damages institutional academic reputation and calls for prompt leadership review.',
          ],
        ),
      'ACA2' => _pair(
          'ACA2',
          [
            '$teacher is noticeably behind the approved termly scheme of work$forSubj$inCls',
            'syllabus delivery by $teacher$inCls ($subj) is lagging behind the scheduled weekly pacing benchmark',
            '$teacher has fallen behind the approved curriculum timeline for $subj$inCls',
            'scheme verification showed $teacher has yet to cover scheduled $subj topics$inCls',
          ],
          [
            'Risks rushing critical topics later in the term and weakens student preparedness for assessments.',
            'Leaves learners behind peers in parallel arms ahead of continuous assessments and exams.',
            'Compresses revision time at term end and reduces depth of conceptual mastery.',
            'Threatens complete curriculum coverage unless a structured catch-up plan is activated.',
          ],
        ),
      'ACA3' => _pair(
          'ACA3',
          [
            '$teacher is progressing well ahead of the approved scheme of work$forSubj$inCls without adequate consolidation',
            '$teacher was found rushing through upcoming $subj topics$inCls faster than the approved pacing plan',
            'scheme audit indicated $teacher jumped ahead of scheduled $subj milestones$inCls',
            'instructional pacing by $teacher in $clsOrRoom ($subj) moved ahead of the termly syllabus schedule',
          ],
          [
            'Leaves slower learners behind before foundational concepts are properly understood and practised.',
            'Misaligns class content with upcoming standardized assessments and departmental trackers.',
            'Sacrifices deep mastery and classroom exercises in favour of hurried syllabus coverage.',
            'Creates inconsistency across parallel arms studying the same subject.',
          ],
        ),
      'ACA4' => _pair(
          'ACA4',
          [
            '$teacher has not provided students$inCls with the termly scheme of work$forSubj',
            'notebook checks revealed $teacher failed to issue the approved $subj topic outline to students$inCls',
            '$teacher omitted issuing the term curriculum roadmap to students$inCls taking $subj',
            '$teacher had not distributed the approved $subj scheme of work to learners$inCls',
          ],
          [
            'Leaves students and parents without clear visibility into termly topics and study expectations.',
            'Prevents learners from reading ahead or tracking missed lessons independently.',
            'Weakens academic transparency and complicates departmental curriculum audits.',
            'Reduces structured self-study habits and exam preparation planning.',
          ],
        ),
      'ACA5' => _pair(
          'ACA5',
          [
            '$teacher has a backlog of unmarked student assignments$forSubj$inCls',
            'spot review of exercise books showed $teacher had not marked recent $subj homework$inCls',
            '$teacher left multiple submitted $subj assignments ungraded$inCls',
            'delayed assignment grading by $teacher was identified in $subj$inCls',
          ],
          [
            'Deprives students of timely corrective feedback needed before advancing to new topics.',
            'Allows conceptual mistakes to persist uncorrected into continuous assessments.',
            'Discourages diligent homework submission when learners see their work left unreviewed.',
            'Delays accurate continuous assessment recording and early academic intervention.',
          ],
        ),
      'ACA6' => _pair(
          'ACA6',
          [
            '$teacher commenced and conducted the $subjPeriod$inCls without first ensuring the classroom was tidy and properly arranged',
            '$teacher failed to enforce basic classroom order, teaching $subj$inCls amid visible litter and disorganised desks',
            '$teacher overlooked classroom cleanliness standards and proceeded with $subj$inCls in an untidy, cluttered room',
            '$teacher did not instruct students to clear scattered materials or align desks before starting $subj$inCls',
          ],
          [
            'Reflects weak classroom stewardship by the teacher and leaves learners in an unhygienic, distracting space.',
            'Signals lax classroom management standards and undermines the school cleanliness culture.',
            'Hampers free teacher circulation between rows and reduces overall instructional focus.',
            'Encourages carelessness toward shared learning spaces when left uncorrected by the teacher.',
          ],
        ),
      'ACA7' => _pair(
          'ACA7',
          [
            '$teacher was teaching with a faint, barely legible whiteboard marker during $subj$inCls',
            '$teacher failed to replace a depleted dry-erase marker before commencing $subj instruction$inCls',
            'whiteboard writing by $teacher$inCls ($subj) was dim and hard to read due to a worn-out marker',
            'poor board visibility persisted as $teacher continued using a faded marker throughout $subj$inCls',
          ],
          [
            'Makes board notes difficult to decipher, especially for students seated toward the rear.',
            'Causes note-copying errors and slows down lesson pacing as learners strain to read.',
            'Leads to eye fatigue, disengagement, and incomplete student notebooks.',
            'Reflects avoidable lack of pre-lesson preparation for basic teaching aids.',
          ],
        ),
      'ACA8' => _pair(
          'ACA8',
          [
            '$teacher provided poorly written $subj lesson notes$inCls that fall short of institutional content standards',
            'review of $subj notes prepared by $teacher$inCls revealed inadequate explanations and messy structure',
            '$teacher issued sketchy, error-prone $subj notes$inCls lacking clear worked examples',
            'substandard note quality delivered by $teacher$forSubj$inCls requires immediate academic improvement',
          ],
          [
            'Leaves learners with weak study material that undermines independent revision and exam readiness.',
            'Introduces conceptual gaps or inaccuracies into students’ permanent reference notes.',
            'Lowers overall academic rigour and weakens departmental quality benchmarks.',
            'Directly impairs student performance during tests and summative examinations.',
          ],
        ),
      'ACA9' => _pair(
          'ACA9',
          [
            '$teacher arrived noticeably late to $clsOrRoom for the scheduled $subjPeriod',
            '$teacher entered $clsOrRoom several minutes after the period bell for $subj had sounded',
            'delayed teacher entry was recorded as $teacher reported behind timetable for $subj$inCls',
            'lateness to class by $teacher left students$inCls waiting idly at the start of $subj',
          ],
          [
            'Cuts into allocated instructional minutes and reduces time for guided practice and Q&A.',
            'Leaves students unattended at period change, inviting noise and corridor disruption.',
            'Models poor time-management habits to learners and disrupts seamless timetable flow.',
            'Contributes to cumulative syllabus lag over the course of the term.',
          ],
        ),
      'ACA10' => _pair(
          'ACA10',
          [
            'although present$inCls, $teacher delayed commencing active $subj teaching well into the period',
            '$teacher spent an extended portion of the $subjPeriod$inCls settling in rather than delivering instruction',
            'noticeable lag before actual teaching delivery was observed from $teacher during $subj$inCls',
            'active $subj teaching by $teacher$inCls began significantly behind the scheduled start of the period',
          ],
          [
            'Wastes prime classroom instructional minutes and erodes time for worked examples.',
            'Encourages student restlessness and loss of academic momentum early in the period.',
            'Forces rushed coverage of key objectives near the closing bell.',
            'Reduces daily instructional effectiveness and student engagement.',
          ],
        ),
      'ACA11' => _pair(
          'ACA11',
          [
            '$teacher locked the door to $clsOrRoom from the inside while conducting $subj',
            '$teacher kept the classroom entrance$ofCls bolted during active timetable hours ($subj)',
            '$teacher restricted open walkthrough access by locking the classroom door during $subj$inCls',
            '$teacher failed to keep the classroom door unlocked during scheduled $subj instruction$inCls',
          ],
          [
            'Obstructs routine supervisory walkthroughs and delays quick emergency response if needed.',
            'Prevents authorised late-arriving students or officers from entering without disrupting class.',
            'Violates institutional open-door safeguarding and transparency guidelines.',
            'Hinders seamless quality assurance monitoring across the academic wing.',
          ],
        ),
      'ACA12' => _pair(
          'ACA12',
          [
            '$teacher did not state or write clear, measurable specific objectives on the board for $subj$inCls',
            '$teacher proceeded with $subj delivery$inCls without displaying specific learning objectives',
            'board inspection showed $teacher omitted the day’s specific objectives$forSubj$inCls',
            '$teacher skipped writing clear instructional objectives before teaching $subj$inCls',
          ],
          [
            'Leaves students uncertain about the exact skills or outcomes expected by the end of the lesson.',
            'Weakens lesson structure and makes end-of-period mastery evaluation less focused.',
            'Reduces alignment between classroom delivery and approved lesson-plan targets.',
            'Makes it harder for supervisors to gauge whether lesson goals were achieved.',
          ],
        ),
      'ACA13' => _pair(
          'ACA13',
          [
            '$teacher did not implement flexible student grouping during the $subjPeriod$inCls',
            '$teacher maintained static whole-class seating without differentiated grouping during $subj$inCls',
            '$teacher failed to organize learners$inCls into collaborative or ability-responsive groups for $subj',
            'non-compliance with flexible grouping methodology was noted in $teacher’s $subj lesson$inCls',
          ],
          [
            'Limits peer-assisted learning and leaves struggling learners without targeted classroom support.',
            'Reduces interactive participation and keeps quieter students passive during instruction.',
            'Misses opportunities to stretch high-ability students while remediating slower learners.',
            'Weakens differentiated instruction standards expected across classrooms.',
          ],
        ),
      'ACA14' => _pair(
          'ACA14',
          [
            '$teacher failed to monitor and enforce student note completion, leaving learners$inCls with incomplete $subj notes',
            '$teacher did not follow up on missing lesson entries across student $subj notebooks$inCls',
            'insufficient note supervision by $teacher resulted in widespread incomplete $subj notes$inCls',
            'weak note-checking accountability by $teacher left several students$inCls behind on required $subj notes',
          ],
          [
            'Reflects inadequate teacher follow-through on student note accountability and leaves learners unprepared for exams.',
            'Widens learning disparities between diligent note-takers and learners falling behind unchecked.',
            'Complicates parental home revision support when notebooks lack complete topic coverage.',
            'Directly risks poor continuous assessment outcomes on topics missing from student books.',
          ],
        ),
      'ACA15' => _pair(
          'ACA15',
          [
            '$teacher recorded a direct academic governance breach during $subj duties$inCls',
            '$teacher failed to comply with core academic operational directives while handling $subj$inCls',
            '$teacher breached established academic delivery standards during the $subjPeriod$inCls',
            'a direct academic compliance gap requiring departmental review was logged against $teacher$inCls ($subj)',
          ],
          [
            'Directly affects instructional quality and departmental compliance standing.',
            'Weakens institutional academic standards and requires prompt Head of Department intervention.',
            'Risks inconsistent learning delivery if corrective steps are not taken promptly.',
            'Requires documented remedial action to maintain school academic benchmarks.',
          ],
        ),
      'ACA16' => _pair(
          'ACA16',
          [
            '$teacher failed to follow up on and close pending classroom disciplinary cases$inCls',
            '$teacher left previously reported student behavioural referrals unresolved without documentation$inCls',
            'delayed administrative follow-through by $teacher left disciplinary issues in $clsOrRoom pending closure',
            '$teacher neglected to escalate or conclude open classroom disciplinary matters$inCls on schedule',
          ],
          [
            'Signals weak teacher follow-through on classroom behaviour and emboldens repeat misconduct.',
            'Delays timely pastoral intervention and parent communication on behavioural trends.',
            'Allows minor classroom friction to fester into bigger disruptions.',
            'Creates gaps in institutional disciplinary logs and accountability trails.',
          ],
        ),
      'ACA17' => _pair(
          'ACA17',
          [
            '$teacher reported for duty in attire that did not meet the school professional staff dress code',
            'non-compliant staff dressing was observed for $teacher during active instructional hours$inCls',
            '$teacher wore casual or unapproved attire contrary to institutional grooming guidelines',
            'professional appearance standards were breached by $teacher while handling $subj duties$inCls',
          ],
          [
            'Undercuts institutional professionalism and the executive image projected to students and visitors.',
            'Weakens staff authority when enforcing uniform and grooming rules among learners.',
            'Dilutes adherence to the workplace dress standard expected across all teaching personnel.',
            'Requires reminder of staff handbook grooming expectations.',
          ],
        ),
      'ACA18' => _pair(
          'ACA18',
          [
            '$teacher struggled to maintain orderly class control and quiet focus during $subj$inCls',
            '$teacher failed to curb rowdy student chatter and side conversations during the $subjPeriod$inCls',
            'weak classroom management was evident as $teacher taught $subj$inCls amid persistent noise',
            '$teacher was unable to keep students attentive and settled throughout the $subj class$inCls',
          ],
          [
            'Severely limits student concentration and disrupts teaching in adjoining classrooms.',
            'Reduces actual learning absorbed during the period as noise drowns out key explanations.',
            'Undermines teacher authority and makes subsequent lessons harder to settle.',
            'Signals an urgent need for classroom management coaching and support.',
          ],
        ),
      'ACA19' => _pair(
          'ACA19',
          [
            '$teacher spent active $subj instructional time seated and marking notebooks instead of teaching$inCls',
            'rather than delivering active instruction$inCls, $teacher was occupied grading student books during $subj',
            '$teacher diverted classroom teaching minutes to mark notes during the scheduled $subjPeriod$inCls',
            '$teacher left students$inCls idle while using the $subj period for routine notebook marking',
          ],
          [
            'Wastes paid instructional minutes on administrative work meant for non-contact periods.',
            'Leaves learners unengaged and increases idle noise or off-task behaviour in class.',
            'Slows syllabus pacing and reduces guided interactive teaching.',
            'Deprives students of structured explanation, questioning, and board demonstrations.',
          ],
        ),
      'ACA20' => _pair(
          'ACA20',
          [
            '$teacher remained seated at the desk throughout active $subj lesson delivery$inCls',
            'passive seated teaching without circulating around the room was observed from $teacher during $subj$inCls',
            '$teacher delivered the $subjPeriod$inCls continuously sitting down instead of actively engaging the room',
            '$teacher failed to move among students and stayed seated during active $subj instruction$inCls',
          ],
          [
            'Lowers classroom energy and allows students seated at the back to lose focus unnoticed.',
            'Prevents real-time checking of student notebooks, posture, and classwork progress.',
            'Reduces visual command of the room and weakens interactive engagement.',
            'Falls short of active, high-presence instructional standards.',
          ],
        ),
      'ACA21' => _pair(
          'ACA21',
          [
            '$teacher was absent from $clsOrRoom during the scheduled $subjPeriod without approved cover',
            '$teacher did not report for the timetabled $subj lesson$inCls, leaving the class unattended',
            'an unexcused classroom absence was logged when $teacher missed the scheduled $subj class$inCls',
            '$teacher failed to attend the timetabled $subjPeriod$inCls, leaving learners idle',
          ],
          [
            'Halts curriculum progression and directly deprives students of scheduled teaching hours.',
            'Leaves learners unsupervised, elevating noise, loitering, and safety risks.',
            'Creates syllabus backlog and disrupts neighboring classes due to unsupervised chatter.',
            'Breaches core instructional duty commitments and requires immediate cover verification.',
          ],
        ),
      'ACA22' => _pair(
          'ACA22',
          [
            '$teacher accumulated an unacceptable backlog of unmarked $subj notebooks$inCls',
            '$teacher failed to review, mark, and sign student $subj notebooks$inCls on schedule',
            'routine notebook sampling showed $teacher left multiple weeks of $subj notes unchecked$inCls',
            '$teacher fell noticeably behind on regular notebook marking duties for $subj$inCls',
          ],
          [
            'Allows copying, spelling, and formula errors in student notes to go uncorrected by the teacher.',
            'Reduces student motivation to keep neat, complete, and accurate notebooks.',
            'Delays early detection of learners who are skipping notes or falling behind.',
            'Compromises the reliability of notebooks as primary exam revision tools.',
          ],
        ),
      'ACA23' => _pair(
          'ACA23',
          [
            '$teacher failed to keep learners alert and actively engaged during $subj$inCls, allowing students to sleep unchecked',
            '$teacher continued lecturing$inCls ($subj) without rousing or re-engaging sleeping students in class',
            'low instructional energy and weak room scanning by $teacher left students dozing off during $subj$inCls',
            '$teacher did not intervene or adjust delivery while learners slept through the $subjPeriod$inCls',
          ],
          [
            'Reflects low lesson interactivity and poor teacher vigilance over classroom engagement.',
            'Leaves disengaged learners missing core explanations and note-taking.',
            'Normalizes passive behaviour during tutorials and lowers overall classroom momentum.',
            'Undermines active pedagogical standards expected of academic staff.',
          ],
        ),
      'ACA24' => _pair(
          'ACA24',
          [
            '$teacher failed to command focused student attention during $subj$inCls, permitting widespread off-task distractions',
            '$teacher did not redirect distracted learners back to active participation throughout the $subjPeriod$inCls',
            'weak instructional presence by $teacher allowed students$inCls to remain visibly distracted during $subj',
            '$teacher continued teaching $subj$inCls without curbing ongoing student side activities and inattention',
          ],
          [
            'Reflects weak classroom engagement and reduces student retention of core explanations.',
            'Allows off-task behaviour to spread across rows and lowers overall lesson productivity.',
            'Results in incomplete classwork and weaker performance in follow-up assessments.',
            'Indicates need for stronger interactive questioning and classroom circulation by the teacher.',
          ],
        ),
      'ACA25' => _pair(
          'ACA25',
          [
            '$teacher did not write the lesson topic or specific objectives on the board during $subj$inCls',
            '$teacher taught $subj$inCls with a blank board header showing neither lesson topic nor objectives',
            'whiteboard inspection revealed $teacher omitted both the $subj topic and specific objectives$inCls',
            '$teacher conducted the $subjPeriod$inCls without displaying the topic or learning goals on the board',
          ],
          [
            'Disorients students regarding the exact topic being taught and how it links to prior lessons.',
            'Leads to untitled, poorly organized student notes that are difficult to revise later.',
            'Violates foundational lesson-presentation standards expected in every classroom.',
            'Makes quality assurance verification of scheme alignment difficult during walkthroughs.',
          ],
        ),
      'ACA26' => _pair(
          'ACA26',
          [
            '$teacher reported late for scheduled examination invigilation duty$inCls',
            'delayed arrival by $teacher held up exam hall supervision readiness$inCls',
            '$teacher failed to arrive before exam start time for assigned invigilation$inCls',
            'lateness to exam invigilation by $teacher caused a supervision gap prior to script distribution',
          ],
          [
            'Delays exam commencement and elevates avoidable anxiety among candidates.',
            'Creates early seating and question-paper distribution bottlenecks across the exam hall.',
            'Weakens examination security during the critical pre-start settling window.',
            'Places unfair coverage strain on punctual co-invigilators and exam officers.',
          ],
        ),
      'ACA27' => _pair(
          'ACA27',
          [
            '$teacher was observed distracted during active examination invigilation$inCls',
            'lapses in focused vigilance were noted as $teacher engaged in distractions during ongoing exams$inCls',
            '$teacher failed to maintain undivided attention while invigilating active assessment papers$inCls',
            'diverted attention by $teacher during exam invigilation$inCls compromised hall monitoring',
          ],
          [
            'Directly jeopardizes examination integrity and creates opportunities for malpractice.',
            'Weakens candidate confidence in fair, strictly supervised assessment conditions.',
            'Breaches mandatory examination invigilation conduct standards.',
            'Undermines institutional credibility in internal and external exam management.',
          ],
        ),
      'ACA28' => _pair(
          'ACA28',
          [
            '$teacher administered unauthorized corporal punishment (beating) to a learner$inCls during $subj',
            '$teacher inflicted physical punishment on a student$inCls in direct violation of safeguarding rules',
            '$teacher used physical beating against a pupil$inCls, breaching the school zero-tolerance policy',
            'corporal punishment was carried out by $teacher$inCls instead of approved non-violent channels',
          ],
          [
            'Severely breaches child protection laws, student safety policies, and institutional ethics.',
            'Causes physical harm and emotional trauma that damages student trust and well-being.',
            'Exposes the school to serious legal, regulatory, and reputational liability.',
            'Violates non-negotiable safeguarding standards requiring immediate executive escalation.',
          ],
        ),
      'ACA29' => _pair(
          'ACA29',
          [
            '$teacher submitted examination reference questions$forSubj$inCls that failed approved standardization criteria',
            '$teacher provided flawed, ambiguous, or unstandardised $subj exam questions$inCls',
            '$teacher submitted poorly vetted $subj exam items lacking balanced difficulty or clear marking guides',
            'quality audit found unstandardised formatting and scope errors in $teacher’s $subj assessment paper',
          ],
          [
            'Compromises assessment fairness, validity, and accurate measurement of student mastery.',
            'Delays exam vetting, typesetting, and printing schedules for the examination committee.',
            'Confuses candidates during testing and can lead to disputed marks or grade distortions.',
            'Adds avoidable rework for Heads of Department and exam officers.',
          ],
        ),
      'ACA30' => _pair(
          'ACA30',
          [
            '$teacher deviated noticeably from the approved regimented lesson plan structure during $subj$inCls',
            '$teacher bypassed required stages of the approved regimented teaching plan while conducting $subj$inCls',
            'instructional delivery by $teacher$inCls ($subj) departed from the school standardized lesson workflow',
            'non-adherence to the prescribed regimented plan template was observed for $teacher$inCls ($subj)',
          ],
          [
            'Weakens instructional consistency and quality predictability across parallel classes.',
            'Omits structured checks for understanding, guided practice, or recap segments.',
            'Reduces effectiveness of standardized pedagogical methods adopted by the school.',
            'Can leave key syllabus sub-skills inadequately reinforced.',
          ],
        ),
      _ => _pair(
          'ACA_DYN_$qCheck',
          [
            '$teacher failed to meet the required standard for ${_clean(checkName).isNotEmpty ? _clean(checkName).toLowerCase() : 'academic compliance'}$forSubj$inCls',
            'non-compliance relating to "${_clean(checkName).isNotEmpty ? _clean(checkName) : 'academic standard'}" was recorded for $teacher during the $subjPeriod$inCls',
            'spot inspection identified a ${_clean(checkName).isNotEmpty ? _clean(checkName).toLowerCase() : 'compliance'} lapse by $teacher in $subj$inCls',
          ],
          [
            'Impacts classroom instructional quality and weakens adherence to school academic standards.',
            'Reduces learning effectiveness for students and calls for timely supervisory follow-up.',
            'Requires prompt corrective action by the teacher to uphold academic excellence.',
          ],
        ),
    };
  }

  static String _resolveKey(String normId, String qCheck) {
    const known = {
      'ACA1','ACA2','ACA3','ACA4','ACA5','ACA6','ACA7','ACA8','ACA9','ACA10',
      'ACA11','ACA12','ACA13','ACA14','ACA15','ACA16','ACA17','ACA18','ACA19','ACA20',
      'ACA21','ACA22','ACA23','ACA24','ACA25','ACA26','ACA27','ACA28','ACA29','ACA30',
    };
    if (known.contains(normId)) return normId;
    if (qCheck.contains('unprofessional misconduct')) return 'ACA1';
    if (qCheck.contains('behind in the scheme')) return 'ACA2';
    if (qCheck.contains('ahead in the scheme')) return 'ACA3';
    if (qCheck.contains('no scheme given')) return 'ACA4';
    if (qCheck.contains('unmarked assignment')) return 'ACA5';
    if (qCheck.contains('dirty') || qCheck.contains('disorganised')) return 'ACA6';
    if (qCheck.contains('faint maker') || qCheck.contains('faint marker')) return 'ACA7';
    if (qCheck.contains('poorly written') || qCheck.contains('quality note')) return 'ACA8';
    if (qCheck.contains('lateness to classroom')) return 'ACA9';
    if (qCheck.contains('lateness in teaching')) return 'ACA10';
    if (qCheck.contains('locked classroom door')) return 'ACA11';
    if (qCheck.contains('specific objectives') && !qCheck.contains('no topic')) return 'ACA12';
    if (qCheck.contains('flexible grouping')) return 'ACA13';
    if (qCheck.contains('incomplete note')) return 'ACA14';
    if (qCheck.contains('directly to academics')) return 'ACA15';
    if (qCheck.contains('pending disciplinary')) return 'ACA16';
    if (qCheck.contains('improper dressing') ||
        qCheck.contains('dress code') ||
        qCheck.contains('grooming')) {
      return 'ACA17';
    }
    if (qCheck.contains('poor class control')) return 'ACA18';
    if (qCheck.contains('marking of notes in class')) return 'ACA19';
    if (qCheck.contains('sitting down')) return 'ACA20';
    if (qCheck.contains('absence from class')) return 'ACA21';
    if (qCheck.contains('unmarked notes')) return 'ACA22';
    if (qCheck.contains('sleeping')) return 'ACA23';
    if (qCheck.contains('distracted')) return 'ACA24';
    if (qCheck.contains('no topic')) return 'ACA25';
    if (qCheck.contains('invigilation')) return 'ACA26';
    if (qCheck.contains('exam') && qCheck.contains('distract')) return 'ACA27';
    if (qCheck.contains('beating')) return 'ACA28';
    if (qCheck.contains('unstandardised') || qCheck.contains('unstandardized')) return 'ACA29';
    if (qCheck.contains('regimented plan')) return 'ACA30';
    return 'ACA_GEN';
  }
}
