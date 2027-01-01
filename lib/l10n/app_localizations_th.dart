// ignore: unused_import
import 'package:intl/intl.dart' as intl;
import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for Thai (`th`).
class AppLocalizationsTh extends AppLocalizations {
  AppLocalizationsTh([String locale = 'th']) : super(locale);

  @override
  String get appTitle => 'Moneko';

  @override
  String get noSpendingYet => 'ยังไม่มีรายจ่าย';

  @override
  String get loginWelcomeBack => 'ยินดีต้อนรับกลับมา';

  @override
  String get orContinueWithEmail => 'หรือดำเนินการต่อด้วยอีเมล';

  @override
  String get emailAddress => 'อีเมล';

  @override
  String get password => 'รหัสผ่าน';

  @override
  String get forgotPassword => 'ลืมรหัสผ่าน?';

  @override
  String get signIn => 'เข้าสู่ระบบ';

  @override
  String get newToMoneko => 'เพิ่งเคยใช้ Moneko ใช่ไหม?';

  @override
  String get createAccount => 'สร้างบัญชี';

  @override
  String get resetYourPassword => 'ตั้งรหัสผ่านใหม่';

  @override
  String get email => 'อีเมล';

  @override
  String get exampleEmail => 'you@example.com';

  @override
  String get cancel => 'ยกเลิก';

  @override
  String get sendResetLink => 'ส่งลิงก์ตั้งรหัสผ่านใหม่';

  @override
  String get passwordResetEmailSent => 'ส่งอีเมลตั้งรหัสผ่านใหม่แล้ว โปรดตรวจสอบกล่องจดหมายของคุณ';

  @override
  String get enterValidEmail => 'โปรดระบุอีเมลที่ถูกต้อง';

  @override
  String passwordMinLength(int min) {
    return 'รหัสผ่านต้องมีอย่างน้อย $min ตัวอักษร';
  }

  @override
  String fullNameMinLength(int min) {
    return 'ชื่อเล่นต้องมีอย่างน้อย $min ตัวอักษร';
  }

  @override
  String get createYourAccount => 'สร้างบัญชีของคุณ';

  @override
  String get fullName => 'ชื่อเล่น';

  @override
  String get createPassword => 'ตั้งรหัสผ่าน';

  @override
  String get showPassword => 'แสดงรหัสผ่าน';

  @override
  String get hidePassword => 'ซ่อนรหัสผ่าน';

  @override
  String get passwordComplexityRequirement => 'รหัสผ่านต้องมีตัวพิมพ์ใหญ่ ตัวพิมพ์เล็ก และตัวเลขอย่างน้อย 1 ตัว';

  @override
  String get passwordRequirementShort => 'รหัสผ่านต้องยาว 8 ตัวอักษรขึ้นไป และมีตัวพิมพ์ใหญ่ ตัวพิมพ์เล็ก และตัวเลข';

  @override
  String get termsAgreement => 'การสร้างบัญชีถือว่าคุณยอมรับข้อตกลงการใช้งานและนโยบายความเป็นส่วนตัวของเรา';

  @override
  String get alreadyHaveAccount => 'มีบัญชีอยู่แล้วใช่ไหม?';

  @override
  String get signInLower => 'เข้าสู่ระบบ';

  @override
  String get continueWithWallet => 'เข้าสู่ระบบด้วย Web3 Wallet';

  @override
  String get signingInWithWallet => 'กำลังเชื่อมต่อ Wallet...';

  @override
  String get verificationCodeSent => 'ส่งรหัสยืนยันแล้ว';

  @override
  String get verifyYourEmail => 'ยืนยันอีเมลของคุณ';

  @override
  String verificationEmailSentTo(String email) {
    return 'เราได้ส่งรหัสยืนยัน 6 หลักไปที่ $email แล้ว';
  }

  @override
  String get enterCompleteCode => 'โปรดกรอกรหัสยืนยัน 6 หลักให้ครบ';

  @override
  String get invalidVerificationCode => 'รหัสยืนยันไม่ถูกต้อง';

  @override
  String get verificationCodeExpired => 'รหัสยืนยันหมดอายุแล้ว โปรดขอรหัสใหม่';

  @override
  String get verifyEmail => 'ยืนยันอีเมล';

  @override
  String get didntReceiveTheCode => 'ไม่ได้รับรหัสใช่ไหม? ลองตรวจสอบในจดหมายขยะ (Junk) หรือ';

  @override
  String resendInSeconds(int seconds) {
    return 'ส่งรหัสใหม่ใน $seconds วินาที';
  }

  @override
  String get resendVerificationEmail => 'ส่งอีเมลยืนยันอีกครั้ง';

  @override
  String get continueWithGoogle => 'เข้าสู่ระบบด้วย Google';

  @override
  String get signingInWithGoogle => 'กำลังเข้าสู่ระบบด้วย Google...';

  @override
  String error(String error) {
    return 'เกิดข้อผิดพลาด';
  }

  @override
  String get errorTitle => 'เกิดข้อผิดพลาด';

  @override
  String get createSplit => 'หารบิล';

  @override
  String get equalShare => 'หารเท่ากัน';

  @override
  String get noCashflowYet => 'ยังไม่มีกระแสเงินสด';

  @override
  String get anErrorOccurred => 'เกิดข้อผิดพลาดบางอย่าง';

  @override
  String get monekoEncounteredAnError => 'Moneko พบข้อผิดพลาด';

  @override
  String get unknownError => 'เกิดข้อผิดพลาดที่ไม่ทราบสาเหตุ';

  @override
  String get goToHome => 'กลับหน้าแรก';

  @override
  String get paymentSuccessfulCheckingSubscription => 'ชำระเงินสำเร็จ! การสมัครสมาชิกของคุณเปิดใช้งานแล้ว';

  @override
  String get paymentFailed => 'ชำระเงินไม่สำเร็จ';

  @override
  String get paymentCanceled => 'ℹ️ ยกเลิกการชำระเงินแล้ว';

  @override
  String get whatsappVerifiedSuccessfully => '✅ ยืนยันเบอร์ WhatsApp สำเร็จแล้ว!';

  @override
  String get settings => 'การตั้งค่า';

  @override
  String get enableNotificationsInSettings => 'โปรดเปิดการแจ้งเตือนของ Moneko ในการตั้งค่าของอุปกรณ์';

  @override
  String get appearance => 'การแสดงผล';

  @override
  String get darkMode => 'โหมดมืด';

  @override
  String get notifications => 'การแจ้งเตือน';

  @override
  String get pushNotifications => 'แจ้งเตือนผ่านแอป (Push Notifications)';

  @override
  String get receiveAlertsAndUpdates => 'รับการแจ้งเตือนและอัปเดตต่างๆ';

  @override
  String get language => 'ภาษา';

  @override
  String get systemDefault => 'ตามระบบ';

  @override
  String get membership => 'แพ็กเกจสมาชิก';

  @override
  String get loading => 'กำลังโหลด...';

  @override
  String get failedToLoadMembership => 'โหลดข้อมูลสมาชิกไม่สำเร็จ';

  @override
  String get couldNotOpenMembershipPage => 'เปิดหน้าแพ็กเกจสมาชิกไม่ได้';

  @override
  String get freePlan => 'แพ็กเกจฟรี';

  @override
  String get freePlanStatus => 'แพ็กเกจฟรี';

  @override
  String get lifetimePlan => 'ตลอดชีพ';

  @override
  String get plusPlan => 'แพ็กเกจ Plus';

  @override
  String get plusMonthlyPlan => 'Plus รายเดือน';

  @override
  String get plusYearlyPlan => 'Plus รายปี';

  @override
  String get activeStatus => 'ใช้งานอยู่';

  @override
  String get activeLifetimeStatus => 'ใช้งานอยู่ • ตลอดชีพ';

  @override
  String get canceledStatus => 'ยกเลิกแล้ว';

  @override
  String get pastDueStatus => 'ค้างชำระ';

  @override
  String get trialStatus => 'อยู่ในช่วงทดลองใช้ฟรี';

  @override
  String trialEndsInDays(int days) {
    return 'ช่วงทดลองใช้ฟรีจะสิ้นสุดในอีก $days วัน';
  }

  @override
  String get trialEnded => 'ช่วงทดลองใช้ฟรีสิ้นสุดแล้ว';

  @override
  String renewsInDays(int days) {
    return 'ต่ออายุในอีก $days วัน';
  }

  @override
  String accessEndsInDays(int days) {
    return 'สมาชิกภาพจะสิ้นสุดในอีก $days วัน';
  }

  @override
  String get subscriptionEnded => 'การสมัครสมาชิกสิ้นสุดแล้ว';

  @override
  String get profile => 'โปรไฟล์';

  @override
  String get errorLoadingProfile => 'โหลดโปรไฟล์ไม่สำเร็จ';

  @override
  String get user => 'ผู้ใช้';

  @override
  String get proBadge => 'PRO';

  @override
  String get whatsAppConnected => 'เชื่อมต่อ WhatsApp แล้ว';

  @override
  String get logExpensesViaWhatsApp => 'จดรายจ่ายผ่านข้อความ WhatsApp';

  @override
  String get connectWhatsApp => 'เชื่อมต่อ WhatsApp';

  @override
  String get newBadge => 'ใหม่';

  @override
  String get logExpensesInstantly => 'จดรายจ่ายทันทีผ่านแชท';

  @override
  String get fast => 'รวดเร็ว';

  @override
  String get photo => 'รูปภาพ';

  @override
  String get autoSync => 'ซิงค์อัตโนมัติ';

  @override
  String get naturalLanguage => 'ภาษาพูด';

  @override
  String get describeExpenseAutomatically => 'แค่พิมพ์บอกรายจ่ายแบบปกติ เราจะจดให้อัตโนมัติ';

  @override
  String get snapReceipt => 'ถ่ายสลิป/ใบเสร็จ';

  @override
  String get snapReceiptDescription => 'ถ่ายรูปใบเสร็จ แล้ว AI จะแกะข้อมูลและบันทึกให้เอง';

  @override
  String get previous => 'ก่อนหน้า';

  @override
  String get next => 'ถัดไป';

  @override
  String get overview => 'ภาพรวม';

  @override
  String get activity => 'ความเคลื่อนไหว';

  @override
  String get accountInformation => 'ข้อมูลบัญชี';

  @override
  String get userId => 'User ID';

  @override
  String get recentActivity => 'ความเคลื่อนไหวล่าสุด';

  @override
  String get noActivityYet => 'ยังไม่มีความเคลื่อนไหว';

  @override
  String get signOut => 'ออกจากระบบ';

  @override
  String get insights => 'ข้อมูลเชิงลึก';

  @override
  String get runningTab => 'ยอดคงเหลือ';

  @override
  String get day30Tab => '30 วัน';

  @override
  String get longTermTab => 'ระยะยาว';

  @override
  String get scenarioTab => 'จำลองสถานการณ์';

  @override
  String get runningAndDailyBalances => 'ยอดคงเหลือสะสมและรายวัน';

  @override
  String get budgetVsSpentDescription => 'เทียบงบที่ตั้งไว้กับรายจ่ายแต่ละวัน พร้อมยอดคงเหลือสะสม';

  @override
  String get runningBalanceLegend => 'ยอดคงเหลือสะสม';

  @override
  String get budgetLegend => 'งบประมาณ';

  @override
  String get spentLegend => 'ใช้จ่ายไป';

  @override
  String get runningBalanceGuide => 'ทำความเข้าใจยอดคงเหลือสะสม';

  @override
  String get runningBalanceIntro => 'กราฟนี้เปรียบเสมือนโค้ชการเงินส่วนตัว มาดูกันว่าบอกอะไรเราได้บ้าง';

  @override
  String get day30LookAhead => 'แนวโน้ม 30 วันข้างหน้า';

  @override
  String get projectedFromTrailing30Days => 'คาดการณ์จากพฤติกรรมย้อนหลัง 30 วัน';

  @override
  String get projectedSpendingLegend => 'คาดการณ์รายจ่าย';

  @override
  String get peek30DaysAhead => 'แอบดูแนวโน้ม 30 วันข้างหน้า';

  @override
  String get day30ForecastIntro => 'คาดการณ์จากพฤติกรรมเดือนที่แล้ว เพื่อเดาว่าเดือนหน้าจะใช้เงินประมาณเท่าไหร่ คล้ายพยากรณ์อากาศสำหรับกระเป๋าตังค์ของคุณ';

  @override
  String get longTermProjection => 'คาดการณ์ระยะยาว';

  @override
  String get basedOnHistoricalAverages => 'อิงตามค่าเฉลี่ยที่ผ่านมา (อัปเดตอัตโนมัติตามข้อมูลของคุณ)';

  @override
  String get month18ProjectionLegend => 'แนวโน้ม 18 เดือน';

  @override
  String get your18MonthHorizon => 'ภาพรวม 18 เดือนของคุณ';

  @override
  String get longTermIntro => 'คาดการณ์จากพฤติกรรมปกติรวมกับแผนการเติบโต เพื่อให้เห็นว่าการตัดสินใจวันนี้จะส่งผลต่ออนาคตยังไง';

  @override
  String get aiScenarioPlanning => 'จำลองสถานการณ์ด้วย AI';

  @override
  String get askAiFinancialAdvisor => 'ถามที่ปรึกษาการเงิน AI ดูสิว่าคุณจะรับมือกับค่าใช้จ่ายในอนาคตไหวไหม';

  @override
  String get canI => 'ฉันสามารถ';

  @override
  String get before => 'ก่อนวันที่';

  @override
  String get beforePrefix => 'ก่อน';

  @override
  String get beforeSuffix => '';

  @override
  String get pickDate => 'เลือกวันที่';

  @override
  String get check => 'ตรวจสอบ';

  @override
  String get enterQuestionAndPickDate => 'โปรดพิมพ์คำถามและเลือกวันที่';

  @override
  String get analyzingScenario => 'กำลังวิเคราะห์สถานการณ์...';

  @override
  String get thisMightTakeAWhile => 'อาจใช้เวลาสักครู่';

  @override
  String get whereTheMoneyWent => 'เงินหายไปไหนหมด';

  @override
  String get categoryTotalsForSelectedRange => 'ยอดรวมแต่ละหมวดหมู่ในช่วงเวลาที่เลือก';

  @override
  String get scenarioCategoriesGuide => 'ทำความเข้าใจหมวดหมู่';

  @override
  String get categoryGuideIntro => 'มองกราฟนี้เป็นภาพมุมสูงที่บอกว่าเงินแต่ละบาทปลิวไปไหนบ้าง มาดูวิธีอ่านกราฟง่ายๆ กันเลย';

  @override
  String get readTheBarChartLikeAPro => 'อ่านกราฟแท่งแบบมือโปร';

  @override
  String get categoryChartDesc => 'สัดส่วนค่าใช้จ่ายตามหมวดหมู่ในช่วงเวลาที่เลือก';

  @override
  String get whyThisViewIsHelpful => 'กราฟนี้ช่วยอะไรได้บ้าง?';

  @override
  String get categoryWhyHelpfulDesc => 'ช่วยให้เห็นหมวดที่กินเงินมากที่สุดได้อย่างรวดเร็ว และตามเทรนด์การใช้จ่ายได้ทัน';

  @override
  String get whatToDoWithTheInsight => 'เอาข้อมูลไปทำอะไรต่อได้บ้าง';

  @override
  String get categoryWhatToDoDesc => 'ใช้ปรับงบประมาณและพฤติกรรมการใช้เงินของคุณให้ดีขึ้น';

  @override
  String get scenarioAnalysis => 'วิเคราะห์สถานการณ์';

  @override
  String get target => 'เป้าหมาย';

  @override
  String get quickStats => 'สถิติคร่าวๆ';

  @override
  String get currentBalance => 'ยอดเงินปัจจุบัน';

  @override
  String get projectedNoChange => 'แนวโน้ม (ถ้าไม่ปรับแผน)';

  @override
  String get avgDailyNet => 'ยอดสุทธิเฉลี่ยต่อวัน';

  @override
  String get noDataAvailable => 'ไม่มีข้อมูล';

  @override
  String get day => 'วัน';

  @override
  String get close => 'ปิด';

  @override
  String get whatYouAreSeeing => 'กราฟนี้บอกอะไร';

  @override
  String get whyItMatters => 'ทำไมถึงสำคัญ';

  @override
  String get howToRespond => 'ควรรับมือยังไง';

  @override
  String get runningBalanceWhatYouSeeDesc => 'ยอดสะสมจะบอกว่าคุณมีเงินเหลือแค่ไหนหลังใช้จ่ายไปในแต่ละวัน ส่วนกราฟแท่งจะเทียบงบที่ตั้งไว้กับยอดที่จ่ายจริง';

  @override
  String get runningBalanceWhyMattersDesc => 'ถือเป็นการเช็คสุขภาพการเงิน ถ้าใช้จ่ายน้อยกว่างบ ก็มีเงินไปเก็บเพิ่ม ถ้าทะลุงบ ก็จะได้รีบปรับพฤติกรรมทัน';

  @override
  String get runningBalanceHowToRespondDesc => 'ใช้กราฟนี้เป็นเหมือนโค้ชส่วนตัว ภูมิใจเมื่อทำตามเป้าได้ ปรับแผนเมื่อจำเป็น และไม่ต้องตึงเกินไป—เราเน้นความสม่ำเสมอ ไม่ใช่ความเพอร์เฟกต์';

  @override
  String get whatTheForecastShows => 'การคาดการณ์บอกอะไร';

  @override
  String get day30WhatShowsDesc => 'เรานำรายรับรายจ่ายจาก 30 วันที่ผ่านมา มาเกลี่ยหาค่าเฉลี่ย เพื่อให้คุณเห็นจังหวะการใช้เงินที่แท้จริงแบบไม่รวมรายจ่ายก้อนโตแบบปุบปับ';

  @override
  String get day30WhyMattersDesc => 'การเห็นงบล่วงหน้าช่วยให้คุณเตรียมพร้อมรู้ว่าช่วงไหนจะใช้เงินเยอะ จะได้กันเงินไว้ก่อน ดีกว่ามานั่งปวดหัวทีหลัง';

  @override
  String get day30HowToPlaySmartDesc => 'มองว่านี่เป็นแค่การสะกิดเตือน ไม่ใช่กฎตายตัว ลองค่อยๆ ปรับการใช้จ่ายทีละนิดให้ทำได้จริง';

  @override
  String get howTheProjectionWorks => 'ระบบคาดการณ์ทำงานยังไง';

  @override
  String get longTermHowWorksDesc => 'เราใช้ค่าเฉลี่ยรายรับรายจ่ายของคุณมาประเมินล่วงหน้า เพื่อดูว่าแผนการเงินของคุณยังมั่นคงไปอีกหลายเดือนข้างหน้าหรือไม่';

  @override
  String get longTermWhyMattersDesc => 'การมองภาพระยะยาวจะช่วยให้เป้าหมายใหญ่ๆ เป็นจริงได้ ช่วยเช็คว่าเงินสำรองฉุกเฉิน การลงทุน หรือแผนซื้อของชิ้นใหญ่ ยังเดินหน้าตามเป้าอยู่ไหม';

  @override
  String get longTermMovesToConsiderDesc => 'ใช้กราฟนี้จำลองการตัดสินใจล่วงหน้า การปรับแผนเล็กๆ ในวันนี้ อาจเห็นผลลัพธ์ที่ยิ่งใหญ่ในอนาคต';

  @override
  String get forMe => 'ส่วนตัว';

  @override
  String get forUs => 'ส่วนรวม';

  @override
  String get home => 'หน้าแรก';

  @override
  String get reminder => 'การแจ้งเตือน';

  @override
  String get analyzingReceipt => 'กำลังวิเคราะห์ใบเสร็จ...';

  @override
  String get analyzingExpense => 'กำลังวิเคราะห์ค่าใช้จ่าย...';

  @override
  String get noExpenseInformationExtracted => 'แกะข้อมูลค่าใช้จ่ายไม่สำเร็จ';

  @override
  String get failedToAnalyzeNoData => 'วิเคราะห์ไม่สำเร็จ: ไม่มีข้อมูลตอบกลับ';

  @override
  String get failedToAnalyze => 'วิเคราะห์ไม่สำเร็จ';

  @override
  String get updateBudget => 'อัปเดตงบ';

  @override
  String get enterNewTotalDailyBudget => 'กรอกงบรวมรายวันใหม่';

  @override
  String get budgetAmount => 'ยอดงบประมาณ';

  @override
  String get save => 'บันทึก';

  @override
  String get enterValidAmountGreaterThan0 => 'โปรดระบุจำนวนเงินที่ถูกต้อง (มากกว่า 0)';

  @override
  String get updatingBudget => 'กำลังอัปเดตงบ...';

  @override
  String get budgetUpdated => 'อัปเดตงบเรียบร้อย';

  @override
  String get failedToUpdateBudget => 'อัปเดตงบไม่สำเร็จ';

  @override
  String get loggedSuccessfully => 'จดบันทึกสำเร็จ';

  @override
  String get expenseUpdatedSuccessfully => 'อัปเดตรายจ่ายสำเร็จ';

  @override
  String get view => 'ดู';

  @override
  String get retry => 'ลองอีกครั้ง';

  @override
  String get failedToCapturePhoto => 'ถ่ายรูปไม่สำเร็จ';

  @override
  String get noSpendingData => 'ยังไม่มีข้อมูลรายจ่าย';

  @override
  String get byCategory => 'ตามหมวดหมู่';

  @override
  String get noExpensesYet => 'ยังไม่มีรายจ่าย';

  @override
  String get startLoggingExpensesToSeeCategories => 'จดรายจ่ายเพื่อดูสัดส่วนตามหมวดหมู่ที่นี่';

  @override
  String get selectDateRange => 'เลือกช่วงเวลา';

  @override
  String get addExpense => 'เพิ่มรายจ่าย';

  @override
  String get describeYourExpense => 'พิมพ์บอกรายจ่ายหรือรายรับของคุณ (ทีละรายการ)';

  @override
  String get enterExpenseDetails => 'เช่น \"เบอร์เกอร์ 150 กาแฟ 60\" หรือ \"แม่ให้เงิน 3000\"';

  @override
  String get addEntry => 'เพิ่มรายการ';

  @override
  String get freeFormText => 'พิมพ์ข้อความ';

  @override
  String get takePhoto => 'ถ่ายรูป';

  @override
  String get transactions => 'รายการธุรกรรม';

  @override
  String get negative => 'รายจ่าย';

  @override
  String get positive => 'รายรับ';

  @override
  String get savingsRate => 'อัตราการออม';

  @override
  String get budgetRunway => 'งบที่เหลือใช้';

  @override
  String get avgDaily => 'เฉลี่ยรายวัน';

  @override
  String get left => 'คงเหลือ';

  @override
  String get spendingBreakdown => 'สัดส่วนรายจ่าย';

  @override
  String get spent => 'ใช้ไปแล้ว';

  @override
  String get today => 'วันนี้';

  @override
  String get yesterday => 'เมื่อวาน';

  @override
  String get thisWeek => 'สัปดาห์นี้';

  @override
  String get lastWeek => 'สัปดาห์ที่แล้ว';

  @override
  String get thisMonth => 'เดือนนี้';

  @override
  String get last7Days => '7 วันที่ผ่านมา';

  @override
  String get last30Days => '30 วันที่ผ่านมา';

  @override
  String get customRange => 'กำหนดช่วงเวลาเอง';

  @override
  String get spentToday => 'จ่ายไปวันนี้';

  @override
  String get spentYesterday => 'จ่ายไปเมื่อวาน';

  @override
  String get spentThisWeek => 'จ่ายไปสัปดาห์นี้';

  @override
  String get spentLastWeek => 'จ่ายไปสัปดาห์ที่แล้ว';

  @override
  String get spentThisMonth => 'จ่ายไปเดือนนี้';

  @override
  String get spentLast30Days => 'จ่ายไป (30 วันที่ผ่านมา)';

  @override
  String get spentCustom => 'จ่ายไป (กำหนดเอง)';

  @override
  String get todaysBudget => 'งบวันนี้';

  @override
  String get yesterdaysBudget => 'งบเมื่อวาน';

  @override
  String get sumOfDailyBudgetsThisWeek => 'รวมงบสัปดาห์นี้';

  @override
  String get sumOfDailyBudgetsLastWeek => 'รวมงบสัปดาห์ที่แล้ว';

  @override
  String get sumOfDailyBudgetsThisMonth => 'รวมงบเดือนนี้';

  @override
  String get sumOfDailyBudgetsLast30Days => 'รวมงบ 30 วันที่ผ่านมา';

  @override
  String get sumOfDailyBudgetsForSelectedRange => 'รวมงบในช่วงเวลาที่เลือก';

  @override
  String get netCashflowToday => 'ยอดเงินสุทธิวันนี้';

  @override
  String get netCashflowYesterday => 'ยอดเงินสุทธิเมื่อวาน';

  @override
  String get netCashflowThisWeek => 'ยอดเงินสุทธิสัปดาห์นี้';

  @override
  String get netCashflowLastWeek => 'ยอดเงินสุทธิสัปดาห์ที่แล้ว';

  @override
  String get netCashflowThisMonth => 'ยอดเงินสุทธิเดือนนี้';

  @override
  String get netCashflowLast30Days => 'ยอดเงินสุทธิ (30 วันที่ผ่านมา)';

  @override
  String get netCashflowCustom => 'ยอดเงินสุทธิ (กำหนดเอง)';

  @override
  String get selectCurrency => 'เลือกสกุลเงิน';

  @override
  String get showLessCurrencies => 'ซ่อนสกุลเงิน';

  @override
  String showAllCurrencies(int count) {
    return 'แสดงสกุลเงินทั้งหมด (อีก $count รายการ)';
  }

  @override
  String get budget => 'งบประมาณ';

  @override
  String get spentLabel => 'จ่ายไป';

  @override
  String get net => 'สุทธิ';

  @override
  String get txn => 'รายการ';

  @override
  String get txns => 'รายการ';

  @override
  String get pleaseEnterExpenseDetails => 'โปรดระบุรายละเอียดรายจ่าย';

  @override
  String get userNotLoggedIn => 'ผู้ใช้ยังไม่ได้เข้าสู่ระบบ';

  @override
  String get errorLoadingHouseholds => 'โหลดข้อมูลสเปซไม่สำเร็จ';

  @override
  String get welcomeToHouseholds => 'ยินดีต้อนรับสู่สเปซ';

  @override
  String get householdsDescription => 'สร้างสเปซที่แชร์ร่วมกันเพื่อติดตามรายจ่ายและจัดการงบกับครอบครัว แฟน หรือแก๊งเพื่อน';

  @override
  String get createHousehold => 'สร้างสเปซ';

  @override
  String get joinWithInvite => 'เข้าร่วมผ่านคำเชิญ';

  @override
  String get pleaseUseInvitationLink => 'โปรดใช้ลิงก์คำเชิญเพื่อเข้าร่วมสเปซ';

  @override
  String get householdName => 'ชื่อสเปซ';

  @override
  String get householdNameHint => 'ตั้งชื่อสเปซ';

  @override
  String get pleaseEnterHouseholdName => 'โปรดระบุชื่อสเปซ';

  @override
  String get errorCreatingHousehold => 'สร้างสเปซไม่สำเร็จ';

  @override
  String get householdsFeature => 'ฟีเจอร์ของสเปซ';

  @override
  String get householdsFeatureDescription => 'แชร์รายจ่าย ติดตามงบ และจัดการเงินร่วมกับสมาชิกในสเปซของคุณ';

  @override
  String get gotIt => 'ตกลง';

  @override
  String get confirmExpense => 'ยืนยันรายจ่าย';

  @override
  String get expenseDetails => 'รายละเอียดรายจ่าย';

  @override
  String get details => 'รายละเอียด';

  @override
  String get category => 'หมวดหมู่';

  @override
  String get currency => 'สกุลเงิน';

  @override
  String get date => 'วันที่';

  @override
  String get time => 'เวลา';

  @override
  String get notes => 'บันทึกย่อ';

  @override
  String get receipt => 'ใบเสร็จ';

  @override
  String get saveExpense => 'บันทึกรายจ่าย';

  @override
  String get shareWithHousehold => 'แชร์กับสเปซ';

  @override
  String get loadingHouseholdMembers => 'กำลังโหลดสมาชิก...';

  @override
  String get selectHouseholdToConfigureSplit => 'เลือกสเปซเพื่อตั้งค่าการหารบิล';

  @override
  String get currencyManagedByHousehold => 'สกุลเงินถูกจัดการโดยสเปซ ไม่สามารถเปลี่ยนได้';

  @override
  String get currencyCannotBeChanged => 'ไม่สามารถเปลี่ยนสกุลเงินได้เมื่อแชร์กับสเปซ';

  @override
  String get cannotEditOthersExpenses => 'แก้ได้เฉพาะรายจ่ายของคุณเท่านั้น';

  @override
  String get failedToLoadImage => 'โหลดรูปภาพไม่สำเร็จ';

  @override
  String get editAmount => 'แก้ไขยอดเงิน';

  @override
  String get amount => 'จำนวนเงิน';

  @override
  String get editNotes => 'แก้ไขบันทึกย่อ';

  @override
  String get addANote => 'เพิ่มบันทึก...';

  @override
  String get noMembersFoundInHousehold => 'ไม่พบสมาชิกในสเปซนี้';

  @override
  String get errorLoadingMembers => 'โหลดสมาชิกไม่สำเร็จ';

  @override
  String get noExpenseToSave => 'ไม่มีรายจ่ายให้บันทึก';

  @override
  String expenseSavedAndShared(String splitInfo) {
    return 'บันทึกและแชร์รายจ่ายแล้ว $splitInfo!';
  }

  @override
  String get expenseSaved => 'บันทึกรายจ่ายแล้ว!';

  @override
  String failedToSave(String error) {
    return 'บันทึกไม่สำเร็จ: $error';
  }

  @override
  String failedToSyncCurrencyPreference(Object error) {
    return 'ซิงค์การตั้งค่าสกุลเงินไม่สำเร็จ: $error';
  }

  @override
  String get currencyUpdatedSuccessfully => 'อัปเดตสกุลเงินสำเร็จ';

  @override
  String retryFailed(Object error) {
    return 'ลองใหม่ไม่สำเร็จ: $error';
  }

  @override
  String iSpentAmountOnCategory(Object amount, Object category, Object currencySymbol) {
    return 'ฉันจ่าย $currencySymbol$amount สำหรับ $category';
  }

  @override
  String get enterNewTotalDailyBudgetDescription => 'กรอกยอดงบรวมรายวันใหม่';

  @override
  String get pleaseSignInToAccessHouseholdFeatures => 'โปรดเข้าสู่ระบบเพื่อใช้งานฟีเจอร์สเปซ';

  @override
  String get quickActions => 'เมนูด่วน';

  @override
  String get members => 'สมาชิก';

  @override
  String get invites => 'คำเชิญ';

  @override
  String get errorLoadingExpenses => 'โหลดรายจ่ายไม่สำเร็จ';

  @override
  String get budgets => 'งบประมาณ';

  @override
  String get loadingHousehold => 'กำลังโหลดสเปซ...';

  @override
  String get remaining => 'คงเหลือ';

  @override
  String get overBudget => 'เกินงบ';

  @override
  String get sharedBudgets => 'งบกองกลาง';

  @override
  String get netPosition => 'ยอดสุทธิ';

  @override
  String get spentByHousehold => 'ยอดจ่ายของสเปซ';

  @override
  String get memberSpending => 'ยอดจ่ายของสมาชิก';

  @override
  String get spentByHouseholdTooltip => 'แสดงยอดเงินรวมที่สมาชิกทุกคนในสเปซจ่ายไปในช่วงเวลาที่เลือก รวมถึงรายจ่ายที่แชร์โดยสมาชิกคนใดคนหนึ่งด้วย';

  @override
  String get manageMoneyTogether => 'จัดการเงินร่วมกับแฟน ครอบครัว หรือเพื่อนร่วมห้องในสเปซเดียวกัน';

  @override
  String get sharedBudgetsExpenses => 'งบและรายจ่ายกองกลาง';

  @override
  String get sharedBudgetsExpensesDesc => 'ตั้งงบ ติดตามการใช้จ่าย และดูว่าเงินกองกลางปลิวไปไหนบ้างแบบเรียลไทม์';

  @override
  String get smartExpenseSplitting => 'หารบิลอัจฉริยะ';

  @override
  String get smartExpenseSplittingDesc => 'คำนวณอัตโนมัติว่าใครต้องจ่ายเท่าไหร่ จะหารเท่าๆ กัน คิดเป็นเปอร์เซ็นต์ หรือระบุยอดเองก็ทำได้';

  @override
  String get stayInSync => 'ซิงค์กันอยู่เสมอ';

  @override
  String get stayInSyncDesc => 'รับการแจ้งเตือนเมื่อมีการเพิ่มรายจ่าย เมื่องบใกล้หมด หรือเมื่อถึงเวลาต้องเคลียร์บิล';

  @override
  String get householdSettings => 'การตั้งค่าสเปซ';

  @override
  String get householdNotFound => 'ไม่พบสเปซ';

  @override
  String get coverPhoto => 'รูปหน้าปก';

  @override
  String get changeCoverPhoto => 'เปลี่ยนรูปหน้าปก';

  @override
  String get saveChanges => 'บันทึกการเปลี่ยนแปลง';

  @override
  String get errorLoadingHousehold => 'โหลดสเปซไม่สำเร็จ';

  @override
  String get householdUpdatedSuccessfully => 'อัปเดตสเปซสำเร็จ';

  @override
  String get failedToUpdateHousehold => 'อัปเดตสเปซไม่สำเร็จ';

  @override
  String get inviteMember => 'เชิญสมาชิก';

  @override
  String get removeMember => 'ลบสมาชิก';

  @override
  String get remove => 'ลบออก';

  @override
  String get confirmRemoveMember => 'คุณแน่ใจหรือไม่ว่าต้องการลบ';

  @override
  String get updatedMemberRole => 'อัปเดตตำแหน่งสมาชิกแล้ว';

  @override
  String get unknown => 'ไม่ทราบ';

  @override
  String get makeAdmin => 'ตั้งเป็นแอดมิน';

  @override
  String get makeMember => 'ตั้งเป็นสมาชิก';

  @override
  String get invitations => 'คำเชิญ';

  @override
  String get errorLoadingInvites => 'โหลดคำเชิญไม่สำเร็จ';

  @override
  String get createInvitation => 'สร้างคำเชิญ';

  @override
  String get pendingInvitations => 'คำเชิญที่รอดำเนินการ';

  @override
  String get noPendingInvitations => 'ไม่มีคำเชิญค้างอยู่';

  @override
  String get invitationHistory => 'ประวัติคำเชิญ';

  @override
  String get noInvitationHistory => 'ไม่มีประวัติคำเชิญ';

  @override
  String get emailOptional => 'อีเมล (ไม่บังคับ)';

  @override
  String get friendEmailExample => 'friend@example.com';

  @override
  String get personalMessageOptional => 'ข้อความส่วนตัว (ไม่บังคับ)';

  @override
  String get joinHouseholdBudget => 'มาร่วมจัดการงบการเงินสเปซเราสิ!';

  @override
  String get expiresIn => 'หมดอายุใน';

  @override
  String get oneDay => '1 วัน';

  @override
  String get threeDays => '3 วัน';

  @override
  String get sevenDays => '7 วัน';

  @override
  String get fourteenDays => '14 วัน';

  @override
  String get thirtyDays => '30 วัน';

  @override
  String get unlimited => 'ไม่มีวันหมดอายุ';

  @override
  String get create => 'สร้าง';

  @override
  String get invitationCreatedSuccessfully => 'สร้างคำเชิญสำเร็จ';

  @override
  String get inviteLinkCopiedToClipboard => 'คัดลอกลิงก์คำเชิญแล้ว!';

  @override
  String get errorCreatingInvite => 'สร้างคำเชิญไม่สำเร็จ';

  @override
  String get revokeInvitation => 'ยกเลิกคำเชิญ';

  @override
  String get confirmRevokeInvitation => 'คุณแน่ใจหรือไม่ว่าต้องการยกเลิกคำเชิญนี้?';

  @override
  String get revoke => 'ยกเลิก';

  @override
  String get invitationRevoked => 'ยกเลิกคำเชิญแล้ว';

  @override
  String get errorRevokingInvite => 'ยกเลิกคำเชิญไม่สำเร็จ';

  @override
  String get anyoneWithLink => 'ใครก็ตามที่มีลิงก์';

  @override
  String get noExpiry => 'ไม่มีวันหมดอายุ';

  @override
  String get expired => 'หมดอายุแล้ว';

  @override
  String get expires => 'หมดอายุ';

  @override
  String get copyLink => 'คัดลอกลิงก์';

  @override
  String get selectCoverImage => 'เลือกรูปหน้าปก';

  @override
  String get failedToLoadImages => 'โหลดรูปภาพไม่สำเร็จ';

  @override
  String get chooseFromGallery => 'เลือกจากคลังภาพ';

  @override
  String get failedToLoad => 'โหลดไม่สำเร็จ';

  @override
  String get imageTooLarge => 'รูปภาพใหญ่เกินไป';

  @override
  String get maxIs => 'ขนาดสูงสุดคือ';

  @override
  String get unsupportedFileFormat => 'ไม่รองรับไฟล์นี้ โปรดใช้ JPG, PNG หรือ WebP';

  @override
  String get cropCoverImage => 'ครอปรูปหน้าปก';

  @override
  String get editBudget => 'แก้ไขงบ';

  @override
  String get budgetDetails => 'รายละเอียดงบ';

  @override
  String get budgetName => 'ชื่องบ';

  @override
  String get period => 'รอบเวลา';

  @override
  String get alertThresholds => 'การตั้งค่าแจ้งเตือน';

  @override
  String get warningThreshold => 'ระดับเตือนเบาๆ (%)';

  @override
  String get alertThreshold => 'ระดับเตือนวิกฤต (%)';

  @override
  String get warningThresholdHelper => 'แจ้งเตือนเมื่องบถูกใช้ถึงเปอร์เซ็นต์นี้';

  @override
  String get alertThresholdHelper => 'แจ้งเตือนแบบจริงจังเมื่อถึงเปอร์เซ็นต์นี้';

  @override
  String get budgetStatus => 'สถานะงบ';

  @override
  String get active => 'ใช้งานอยู่';

  @override
  String get inactive => 'ปิดใช้งาน';

  @override
  String get deletingBudget => 'กำลังลบงบ...';

  @override
  String get savingChanges => 'กำลังบันทึก...';

  @override
  String get budgetNameCannotBeEmpty => 'โปรดตั้งชื่องบ';

  @override
  String get pleaseEnterValidAmount => 'โปรดระบุจำนวนเงินให้ถูกต้อง';

  @override
  String get warningThresholdRange => 'ระดับเตือนเบาๆ ต้องอยู่ระหว่าง 0 ถึง 100';

  @override
  String get alertThresholdRange => 'ระดับเตือนวิกฤตต้องอยู่ระหว่าง 0 ถึง 100';

  @override
  String get warningThresholdLessThanAlert => 'ระดับเตือนเบาๆ ต้องน้อยกว่าหรือเท่ากับระดับเตือนวิกฤต';

  @override
  String get deleteBudget => 'ลบงบ';

  @override
  String get confirmDeleteBudget => 'คุณแน่ใจหรือไม่ว่าต้องการลบ';

  @override
  String get thisActionCannotBeUndone => 'การดำเนินการนี้ไม่สามารถย้อนกลับได้';

  @override
  String get budgetUpdatedSuccessfully => 'อัปเดตงบสำเร็จ';

  @override
  String get budgetDeletedSuccessfully => 'ลบงบสำเร็จ';

  @override
  String get categoryTransfers => 'โอนเงิน';

  @override
  String get categoryShopping => 'ช้อปปิ้ง';

  @override
  String get categoryUtilities => 'สาธารณูปโภค';

  @override
  String get categoryEntertainment => 'ความบันเทิง';

  @override
  String get categoryEntertainmentSubscriptions => 'สมาชิกรายเดือน/บันเทิง';

  @override
  String get categoryRestaurants => 'ร้านอาหาร';

  @override
  String get categoryFood => 'อาหาร';

  @override
  String get categoryGroceries => 'ของใช้ในบ้าน';

  @override
  String get categoryTransport => 'การเดินทาง';

  @override
  String get categoryTransportation => 'การเดินทาง';

  @override
  String get categoryTravel => 'ท่องเที่ยว';

  @override
  String get categoryFlights => 'เที่ยวบิน';

  @override
  String get categoryVacation => 'ทริปพักผ่อน';

  @override
  String get categoryHealth => 'สุขภาพ';

  @override
  String get categoryMedical => 'การรักษาพยาบาล';

  @override
  String get categoryText => 'ข้อความ';

  @override
  String get categoryEducation => 'การศึกษา';

  @override
  String get categoryTuition => 'ค่าเทอม';

  @override
  String get categorySubscriptions => 'ค่าสมาชิก/รายเดือน';

  @override
  String get categoryServices => 'บริการต่างๆ';

  @override
  String get categoryHousing => 'ที่อยู่อาศัย';

  @override
  String get categoryRent => 'ค่าเช่า';

  @override
  String get categoryMortgage => 'ผ่อนบ้าน';

  @override
  String get categoryBills => 'บิลต่างๆ';

  @override
  String get categoryInsurance => 'ประกันภัย';

  @override
  String get categorySavings => 'เงินออม';

  @override
  String get categoryInvestment => 'การลงทุน';

  @override
  String get categoryInvestments => 'การลงทุน';

  @override
  String get categoryIncome => 'รายรับ';

  @override
  String get categorySalary => 'เงินเดือน';

  @override
  String get categoryBonus => 'โบนัส';

  @override
  String get categoryPets => 'สัตว์เลี้ยง';

  @override
  String get categoryKids => 'ลูก/เด็ก';

  @override
  String get categoryFamily => 'ครอบครัว';

  @override
  String get categoryGifts => 'ของขวัญ';

  @override
  String get categoryCharity => 'บริจาค';

  @override
  String get categoryFees => 'ค่าธรรมเนียม';

  @override
  String get categoryLoan => 'จ่ายเงินกู้';

  @override
  String get categoryLoans => 'สินเชื่อ/เงินกู้';

  @override
  String get categoryDebt => 'จ่ายหนี้';

  @override
  String get categoryPersonalCare => 'ของใช้ส่วนตัว';

  @override
  String get categoryBeauty => 'ความงาม';

  @override
  String get categoryMisc => 'จิปาถะ';

  @override
  String get categoryUncategorized => 'ไม่ได้จัดหมวดหมู่';

  @override
  String get categoryTips => 'ทิป';

  @override
  String get categoryRentalIncome => 'ค่าเช่ารับ';

  @override
  String get categoryInterestIncome => 'ดอกเบี้ยรับ';

  @override
  String get categoryCashback => 'เงินคืน (Cashback)';

  @override
  String get categoryPension => 'เงินบำนาญ';

  @override
  String get categoryFoodAndDrinks => 'อาหารและเครื่องดื่ม';

  @override
  String get categoryTakeoutDelivery => 'เดลิเวอรี่และสั่งกลับบ้าน';

  @override
  String get categoryCoffeeTea => 'คาเฟ่ ชา กาแฟ';

  @override
  String get categorySnacks => 'ขนมและของว่าง';

  @override
  String get categoryHouseholdSupplies => 'ของใช้ในบ้าน';

  @override
  String get categoryCleaningSupplies => 'อุปกรณ์ทำความสะอาด';

  @override
  String get categoryHomeRepairs => 'ซ่อมแซมบ้าน';

  @override
  String get categoryHomeServices => 'บริการดูแลบ้าน';

  @override
  String get categoryFurniture => 'เฟอร์นิเจอร์';

  @override
  String get categoryAppliances => 'เครื่องใช้ไฟฟ้า';

  @override
  String get categoryHomeDecor => 'ของแต่งบ้าน';

  @override
  String get categoryElectricity => 'ค่าไฟ';

  @override
  String get categoryWater => 'ค่าน้ำ';

  @override
  String get categoryHeatingGas => 'ค่าแก๊ส/ทำความร้อน';

  @override
  String get categoryInternet => 'ค่าเน็ต';

  @override
  String get categoryPhoneBill => 'ค่าโทรศัพท์';

  @override
  String get categoryTrashRecycling => 'ค่าเก็บขยะ';

  @override
  String get categoryHomeSecurity => 'ระบบรักษาความปลอดภัย';

  @override
  String get categoryLaundryDryCleaning => 'ซักรีด/ซักแห้ง';

  @override
  String get categoryMovingCosts => 'ค่าขนย้าย';

  @override
  String get categoryStorage => 'ค่าเช่าที่เก็บของ';

  @override
  String get categoryClothingShoes => 'เสื้อผ้าและรองเท้า';

  @override
  String get categoryPublicTransport => 'ขนส่งสาธารณะ';

  @override
  String get categoryTaxiRideApps => 'แท็กซี่/เรียกรถ';

  @override
  String get categoryFuelGas => 'ค่าน้ำมัน';

  @override
  String get categoryParking => 'ค่าที่จอดรถ';

  @override
  String get categoryTolls => 'ค่าทางด่วน';

  @override
  String get categoryCarRepairs => 'ซ่อมบำรุงรถ';

  @override
  String get categoryCarInsurance => 'ประกันรถยนต์';

  @override
  String get categoryCarParts => 'อะไหล่รถ';

  @override
  String get categoryCarRental => 'เช่ารถ';

  @override
  String get categoryBikeScooter => 'จักรยาน/สกู๊ตเตอร์';

  @override
  String get categoryHotels => 'โรงแรม/ที่พัก';

  @override
  String get categoryTravelInsurance => 'ประกันเดินทาง';

  @override
  String get categoryTravelActivities => 'กิจกรรมท่องเที่ยว';

  @override
  String get categoryLuggageGear => 'อุปกรณ์เดินทาง';

  @override
  String get categoryPassportVisaFees => 'ค่าทำพาสปอร์ต/วีซ่า';

  @override
  String get categoryMedicalCare => 'การรักษาพยาบาล';

  @override
  String get categoryPharmacy => 'ยา/ร้านขายยา';

  @override
  String get categoryDentalCare => 'ทำฟัน';

  @override
  String get categoryEyeCare => 'ดูแลสายตา/แว่นตา';

  @override
  String get categoryMentalHealth => 'ดูแลสุขภาพจิต';

  @override
  String get categoryTherapy => 'จิตบำบัด';

  @override
  String get categoryFitnessGym => 'ฟิตเนส/ยิม';

  @override
  String get categorySportsExercise => 'กีฬา/ออกกำลังกาย';

  @override
  String get categorySupplements => 'อาหารเสริม';

  @override
  String get categoryBeautyCosmetics => 'ความงาม/เครื่องสำอาง';

  @override
  String get categorySpaMassage => 'สปาและนวด';

  @override
  String get categoryChildcare => 'พี่เลี้ยงเด็ก/เนอสเซอรี่';

  @override
  String get categorySchoolSupplies => 'อุปกรณ์การเรียน';

  @override
  String get categoryKidsActivities => 'กิจกรรมลูก';

  @override
  String get categoryKidsClothing => 'เสื้อผ้าเด็ก';

  @override
  String get categoryToysGames => 'ของเล่นและเกม';

  @override
  String get categoryBabySupplies => 'ของใช้เด็กอ่อน';

  @override
  String get categoryPetFood => 'อาหารสัตว์เลี้ยง';

  @override
  String get categoryPetTreats => 'ขนมสัตว์เลี้ยง';

  @override
  String get categoryVetVisits => 'หาหมอสัตว์';

  @override
  String get categoryPetMedicine => 'ยาสัตว์เลี้ยง';

  @override
  String get categoryPetGrooming => 'อาบน้ำตัดขนสัตว์';

  @override
  String get categoryPetSupplies => 'ของใช้สัตว์เลี้ยง';

  @override
  String get categoryPetInsurance => 'ประกันสัตว์เลี้ยง';

  @override
  String get categoryPetBoardingSitting => 'ฝากเลี้ยงสัตว์';

  @override
  String get categoryWorkSupplies => 'อุปกรณ์ทำงาน';

  @override
  String get categoryHomeOffice => 'โฮมออฟฟิศ';

  @override
  String get categorySoftwareTools => 'ซอฟต์แวร์และแอป';

  @override
  String get categoryCloudStorage => 'Cloud Storage';

  @override
  String get categoryCoursesClasses => 'คอร์สเรียน';

  @override
  String get categoryBooksStudyMaterials => 'หนังสือและสื่อการเรียน';

  @override
  String get categoryExamsCertificates => 'ค่าสอบ/ใบเซอร์';

  @override
  String get categoryCoworkingSpace => 'Co-working Space';

  @override
  String get categoryProfessionalServices => 'บริการเฉพาะทาง';

  @override
  String get categoryBusinessExpenses => 'ค่าใช้จ่ายธุรกิจ';

  @override
  String get categoryAdsMarketing => 'ค่าโฆษณา/การตลาด';

  @override
  String get categoryLicensingFees => 'ค่าลิขสิทธิ์และธรรมเนียม';

  @override
  String get categoryMoviesShows => 'ดูหนัง/ซีรีส์';

  @override
  String get categoryMusicStreaming => 'ฟังเพลง/สตรีมมิ่ง';

  @override
  String get categoryGamesApps => 'เกมและแอป';

  @override
  String get categoryHobbies => 'งานอดิเรก';

  @override
  String get categoryCraftsArt => 'งานคราฟต์/ศิลปะ';

  @override
  String get categorySportsClubs => 'สโมสรกีฬา';

  @override
  String get categoryConcertsEvents => 'คอนเสิร์ตและอีเวนต์';

  @override
  String get categoryBarsDrinks => 'บาร์/ปาร์ตี้';

  @override
  String get categoryDating => 'ออกเดท';

  @override
  String get categoryPartiesHosting => 'จัดปาร์ตี้';

  @override
  String get categoryCollectibles => 'ของสะสม';

  @override
  String get categoryFreelanceIncome => 'รายได้ฟรีแลนซ์';

  @override
  String get categoryRefunds => 'เงินคืน';

  @override
  String get categoryLoanPayments => 'จ่ายสินเชื่อ';

  @override
  String get categoryDebtPayments => 'จ่ายหนี้';

  @override
  String get categoryBankFees => 'ค่าธรรมเนียมธนาคาร';

  @override
  String get categoryTaxes => 'จ่ายภาษี';

  @override
  String get categoryFines => 'ค่าปรับ';

  @override
  String get categoryGovernmentServices => 'บริการภาครัฐ';

  @override
  String get categoryPostDelivery => 'ไปรษณีย์และขนส่ง';

  @override
  String get categoryReligiousSpiritual => 'ทำบุญ/ศาสนา';

  @override
  String get categoryCommunityEvents => 'กิจกรรมเพื่อสังคม';

  @override
  String get categoryEnvironmentalGreen => 'รักษ์โลก';

  @override
  String get categoryMiscellaneous => 'จิปาถะ';

  @override
  String get categoryGroupLifeHome => 'บ้านและชีวิตประจำวัน';

  @override
  String get categoryGroupTravelTransport => 'การเดินทางและพาหนะ';

  @override
  String get categoryGroupHealthWellness => 'สุขภาพร่างกายและจิตใจ';

  @override
  String get categoryGroupKids => 'ลูกและครอบครัว';

  @override
  String get categoryGroupPets => 'สัตว์เลี้ยง';

  @override
  String get categoryGroupWorkLearning => 'ทำงานและการเรียนรู้';

  @override
  String get categoryGroupFunSocial => 'บันเทิงและสังสรรค์';

  @override
  String get categoryGroupMoneyInOut => 'การเงินและหนี้สิน';

  @override
  String get categoryGroupCommunityServices => 'สังคมและบริการสาธารณะ';

  @override
  String get categoryGroupMisc => 'หมวดหมู่อื่นๆ';

  @override
  String get deleteBudgetCannotBeUndone => 'การลบจะไม่สามารถย้อนกลับได้';

  @override
  String get delete => 'ลบ';

  @override
  String get failedToDeleteBudget => 'ลบงบไม่สำเร็จ';

  @override
  String get owner => 'เจ้าของ';

  @override
  String get admin => 'แอดมิน';

  @override
  String get member => 'สมาชิก';

  @override
  String get pending => 'รอดำเนินการ';

  @override
  String get accepted => 'เข้าร่วมแล้ว';

  @override
  String get revoked => 'ยกเลิกแล้ว';

  @override
  String get tapToChangeCover => 'แตะเพื่อเปลี่ยนหน้าปก';

  @override
  String get personalMessageHint => 'พูดอะไรสักหน่อยกับคนที่คุณเชิญ (เช่น \"มาจัดการงบด้วยกันเถอะ!\")';

  @override
  String get invitationExpiresIn => 'คำเชิญหมดอายุใน';

  @override
  String daysCount(int days) {
    return '$days วัน';
  }

  @override
  String get createHouseholdDescription => 'สร้างสเปซเพื่อติดตามงบและค่าใช้จ่ายร่วมกับครอบครัวหรือเพื่อน';

  @override
  String get uploadingImage => 'กำลังอัปโหลดรูปภาพ...';

  @override
  String get creating => 'กำลังสร้าง...';

  @override
  String get generatingInvite => 'กำลังสร้างลิงก์เชิญ...';

  @override
  String get pleaseSelectValidCurrency => 'โปรดเลือกสกุลเงินสำหรับสเปซ';

  @override
  String nameMaxLength(int max) {
    return 'ชื่อต้องยาวไม่เกิน $max ตัวอักษร';
  }

  @override
  String get createHouseholdPage => 'สร้างสเปซ';

  @override
  String get invitationPersonalMessageInput => 'ข้อความส่วนตัว (ไม่บังคับ)';

  @override
  String get householdNameInput => 'ชื่อสเปซ';

  @override
  String get invitationExpirationSelector => 'เวลาหมดอายุของคำเชิญ';

  @override
  String get unlimitedExpiration => 'ไม่มีวันหมดอายุ';

  @override
  String daysExpiration(int days) {
    return 'หมดอายุใน $days วัน';
  }

  @override
  String get householdInformation => 'ข้อมูลสเปซ';

  @override
  String get creatingHousehold => 'กำลังสร้างสเปซ...';

  @override
  String get createHouseholdButton => 'สร้างสเปซ';

  @override
  String get searchExpenses => 'ค้นหารายจ่าย...';

  @override
  String get clearAll => 'ล้างตัวกรอง';

  @override
  String get allCategories => 'ทุกหมวดหมู่';

  @override
  String get allMembers => 'สมาชิกทุกคน';

  @override
  String get balanceSummary => 'สรุปยอดคงค้าง';

  @override
  String get youAreOwed => 'คุณจะได้คืน';

  @override
  String get youOwe => 'คุณต้องจ่าย';

  @override
  String get youOweOthers => 'คุณต้องจ่ายคนอื่น';

  @override
  String get othersOweYou => 'คนอื่นต้องจ่ายคุณ';

  @override
  String get viewDetails => 'ดูรายละเอียด';

  @override
  String get settleUp => 'เคลียร์บิล';

  @override
  String get markExpensesAsSettled => 'กดเคลียร์บิลเพื่ออัปเดตยอดค้างชำระ';

  @override
  String get whoAreYouSettlingWith => 'คุณจะเคลียร์บิลกับใคร?';

  @override
  String get selectMember => 'เลือกสมาชิก';

  @override
  String get amountToSettle => 'ยอดที่ต้องเคลียร์';

  @override
  String get howDidYouSettle => 'คุณจ่ายด้วยวิธีไหน?';

  @override
  String get cash => 'เงินสด';

  @override
  String get paidInCash => 'จ่ายเป็นเงินสด';

  @override
  String get bankTransfer => 'โอนเงิน';

  @override
  String get transferredViaBank => 'โอนผ่านแอปธนาคาร';

  @override
  String get mobilePayment => 'แอปจ่ายเงิน/สแกนจ่าย';

  @override
  String get venmoPaypalEtc => 'พร้อมเพย์, TrueMoney, ฯลฯ';

  @override
  String get search => 'ค้นหา';

  @override
  String get noData => 'ไม่มีข้อมูล';

  @override
  String get filterTransactions => 'กรองรายการ';

  @override
  String get noTransactionsFound => 'ไม่พบรายการ';

  @override
  String get failedToLoadHouseholdTransactions => 'โหลดรายการของสเปซไม่สำเร็จ';

  @override
  String get reset => 'รีเซ็ต';

  @override
  String get apply => 'นำไปใช้';

  @override
  String get expenses => 'รายจ่าย';

  @override
  String get dateRange => 'ช่วงวันที่';

  @override
  String get noMatchingExpenses => 'ไม่พบรายจ่ายที่ตรงกับตัวกรอง';

  @override
  String get startLoggingExpenses => 'จดรายจ่ายแรกของคุณเพื่อให้แสดงข้อมูลที่นี่';

  @override
  String get tryAdjustingFilters => 'ลองปรับตัวกรองใหม่ดูสิ';

  @override
  String get split => 'หารบิล';

  @override
  String get note => 'โน้ต';

  @override
  String get currencyCannotBeChangedWhenSharing => 'เปลี่ยนสกุลเงินไม่ได้เมื่อแชร์กับสเปซ';

  @override
  String get createBudget => 'ตั้งงบ';

  @override
  String get pleaseEnterABudgetName => 'โปรดตั้งชื่องบ';

  @override
  String get pleaseEnterAValidAmountGreaterThan0 => 'โปรดระบุยอดเงินให้ถูกต้อง (มากกว่า 0)';

  @override
  String get warningThresholdMustBeBetween0And100 => 'ระดับแจ้งเตือนต้องอยู่ระหว่าง 0 ถึง 100%';

  @override
  String get alertThresholdMustBeBetween0And100 => 'ระดับเตือนวิกฤตต้องอยู่ระหว่าง 0 ถึง 100%';

  @override
  String get warningThresholdMustBeLessThanOrEqualToAlert => 'ระดับเตือนเบาๆ ต้องน้อยกว่าหรือเท่ากับระดับเตือนวิกฤต';

  @override
  String get budgetCreatedSuccessfully => 'สร้างงบสำเร็จแล้ว!';

  @override
  String get failedToCreateBudget => 'สร้างงบไม่สำเร็จ';

  @override
  String get groceriesRentEntertainment => 'เช่น ของใช้ ค่าเช่า หรือช้อปปิ้ง';

  @override
  String get budgetType => 'ประเภทงบ';

  @override
  String get sharedWithAllHouseholdMembers => 'แชร์กับสมาชิกทุกคนในสเปซ';

  @override
  String get personalBudgetForYourExpensesOnly => 'งบส่วนตัว (เห็นเฉพาะคุณ)';

  @override
  String get countSplitPortionOnly => 'คิดเฉพาะส่วนที่ฉันต้องจ่าย';

  @override
  String get onlyCountYourPortionOfSplitExpenses => 'นับยอดเข้าในงบนี้เฉพาะส่วนแบ่งที่คุณต้องจ่ายเท่านั้น';

  @override
  String get joinHousehold => 'เข้าร่วมสเปซ';

  @override
  String get joinAHousehold => 'เข้าร่วมสเปซ';

  @override
  String get enterYourInvitationLinkToJoin => 'ใส่ลิงก์คำเชิญเพื่อเข้าสเปซ\nและจัดการเงินร่วมกัน';

  @override
  String get pasteTheInvitationLinkYouReceived => 'วางลิงก์คำเชิญที่คุณได้รับมา';

  @override
  String get pasteInvitationLink => 'วางลิงก์คำเชิญ';

  @override
  String get pleaseEnterAnInvitationLink => 'โปรดวางลิงก์คำเชิญ';

  @override
  String get pleaseEnterAValidInvitationLink => 'ลิงก์คำเชิญไม่ถูกต้อง';

  @override
  String get paste => 'วาง';

  @override
  String get validating => 'กำลังตรวจสอบ...';

  @override
  String get continueAction => 'ต่อไป';

  @override
  String get welcomeAboard => 'ยินดีต้อนรับ!';

  @override
  String get youreNowPartOfTheHousehold => 'คุณได้เข้าร่วมสเปซนี้แล้ว\nมาเริ่มจัดการเงินด้วยกันเลย!';

  @override
  String get thisWillOnlyTakeAMoment => 'รอสักครู่นะ...';

  @override
  String get unableToJoin => 'เข้าร่วมไม่สำเร็จ';

  @override
  String get tryAgain => 'ลองอีกครั้ง';

  @override
  String get goToHousehold => 'ไปที่สเปซ';

  @override
  String get expiresSoon => 'ใกล้หมดอายุ';

  @override
  String invitationValidUntil(String formattedDate) {
    return 'คำเชิญใช้ได้จนถึง $formattedDate';
  }

  @override
  String get whatYoullGet => 'สิ่งที่คุณทำได้';

  @override
  String get viewSharedBudgetsAndExpenses => 'ดูงบและรายจ่ายกองกลาง';

  @override
  String get trackHouseholdFinancialHealth => 'ติดตามสุขภาพการเงินของสเปซ';

  @override
  String get collaborateOnFinancialDecisions => 'ตัดสินใจเรื่องการเงินร่วมกัน';

  @override
  String get household => 'สเปซ';

  @override
  String get viewAll => 'ดูทั้งหมด';

  @override
  String get manage => 'จัดการ';

  @override
  String get noBudgetsYet => 'ยังไม่ได้ตั้งงบ';

  @override
  String get createSharedBudgetDescription => 'สร้างงบกองกลางเพื่อติดตามรายจ่ายร่วมกัน';

  @override
  String get errorLoadingBudgets => 'โหลดงบไม่สำเร็จ';

  @override
  String get recentSplits => 'รายการหารบิลล่าสุด';

  @override
  String get invite => 'เชิญ';

  @override
  String get last6Months => '6 เดือนที่ผ่านมา';

  @override
  String get thisYear => 'ปีนี้';

  @override
  String get allTime => 'ทั้งหมด';

  @override
  String get splitExpense => 'หารบิล';

  @override
  String get percent => 'เปอร์เซ็นต์';

  @override
  String get splitShare => 'ส่วนแบ่ง';

  @override
  String get owes => 'ต้องจ่าย';

  @override
  String splitAmountsMustEqual(String currency, String amount) {
    return 'ยอดที่หารต้องรวมกันได้ $currency$amount';
  }

  @override
  String get percentagesMustTotal100 => 'เปอร์เซ็นต์รวมกันต้องได้ 100%';

  @override
  String get eachPersonMustHaveAtLeast1Share => 'แต่ละคนต้องมีส่วนแบ่งอย่างน้อย 1 ส่วน';

  @override
  String get whatsappVerified => 'ยืนยัน WhatsApp แล้ว';

  @override
  String get whatsappVerification => 'ยืนยันเบอร์ WhatsApp';

  @override
  String get yourWhatsAppNumberIsSuccessfullyLinked => 'เชื่อมต่อเบอร์ WhatsApp ของคุณสำเร็จแล้ว';

  @override
  String get verifyingYourWhatsAppNumber => 'กำลังยืนยันเบอร์ WhatsApp ของคุณ...';

  @override
  String get enterThe6DigitCodeFromWhatsApp => 'กรอกรหัส 6 หลักจาก WhatsApp';

  @override
  String get pleaseEnterThe6DigitVerificationCode => 'โปรดกรอกรหัสยืนยัน 6 หลัก';

  @override
  String get failedToVerifyCode => 'ยืนยันรหัสไม่สำเร็จ';

  @override
  String get failedToVerifyCodePleaseTryAgain => 'ยืนยันรหัสไม่สำเร็จ โปรดลองอีกครั้ง';

  @override
  String get codeAutoFilledFromVerificationLink => 'กรอกรหัสอัตโนมัติจากลิงก์ยืนยันแล้ว';

  @override
  String whatsappLinkConfirmNumber(Object digits) {
    return 'การดำเนินการนี้จะเชื่อมต่อเบอร์ WhatsApp ที่ลงท้ายด้วย $digits กับบัญชี Moneko ของคุณ ผู้ที่ใช้เบอร์นี้จะดูและแก้ไขข้อมูลของคุณได้ ยืนยันเฉพาะเมื่อเป็นเบอร์ของคุณเท่านั้น';
  }

  @override
  String get verify => 'ยืนยัน';

  @override
  String get verifying => 'กำลังยืนยัน...';

  @override
  String get avatarStudio => 'สร้างอวตาร';

  @override
  String get preview => 'พรีวิว';

  @override
  String get colors => 'สี';

  @override
  String get randomize => 'สุ่ม';

  @override
  String get saveAvatar => 'บันทึกอวตาร';

  @override
  String get saving => 'กำลังบันทึก...';

  @override
  String get skipForNow => 'ข้ามไปก่อน';

  @override
  String get selectColor => 'เลือกสี';

  @override
  String get failedToSaveAvatar => 'บันทึกอวตารไม่สำเร็จ';

  @override
  String get hair => 'ทรงผม';

  @override
  String get eyes => 'ดวงตา';

  @override
  String get mouth => 'ปาก';

  @override
  String get background => 'พื้นหลัง';

  @override
  String get face => 'ใบหน้า';

  @override
  String get ears => 'หู';

  @override
  String get shirts => 'เสื้อ';

  @override
  String get brow => 'คิ้ว';

  @override
  String get nose => 'จมูก';

  @override
  String get blush => 'แก้ม';

  @override
  String get accessories => 'เครื่องประดับ';

  @override
  String get stars => 'ดาว';

  @override
  String get recurring => 'รายการประจำ';

  @override
  String get manageYourRecurringTransactions => 'จัดการบิลและรายการที่เกิดซ้ำทุกเดือน';

  @override
  String get errorLoadingData => 'โหลดข้อมูลไม่สำเร็จ';

  @override
  String get deleteRecurringTransaction => 'ลบรายการประจำ';

  @override
  String get areYouSureYouWantToDeleteThisRecurringTransaction => 'คุณแน่ใจหรือไม่ว่าต้องการลบรายการประจำนี้?';

  @override
  String get recurringTransactionDeleted => 'ลบรายการประจำแล้ว';

  @override
  String get transactionDeleted => 'ลบรายการแล้ว';

  @override
  String get recentTransactions => 'รายการล่าสุด';

  @override
  String get failedToDeleteRecurringTransaction => 'ลบรายการประจำไม่สำเร็จ';

  @override
  String get deleteEntireSeries => 'ลบรายการประจำนี้ทั้งหมด';

  @override
  String get skipNextOccurrence => 'ข้ามรอบนี้';

  @override
  String get deleteRecurringChoiceDescription => 'คุณต้องการข้ามแค่รอบนี้ หรือลบรายการประจำนี้ทิ้งทั้งหมด?';

  @override
  String get occurrenceSkipped => 'ข้ามรอบนี้แล้ว';

  @override
  String get currencyIsManagedByHousehold => 'สกุลเงินถูกจัดการโดยสเปซ เปลี่ยนไม่ได้นะ';

  @override
  String get buyALaptop => 'ซื้อแล็ปท็อปราคา 35,000 บาท';

  @override
  String get selectTargetDate => 'เลือกวันที่';

  @override
  String scenarioQuestionTemplate(String action, String date) {
    return 'ฉันสามารถ $action ก่อน $date ได้ไหม?';
  }

  @override
  String get scenarioDateFormat => 'dd/MM/yyyy';

  @override
  String analysisFailed(String error) {
    return 'วิเคราะห์ไม่สำเร็จ: $error';
  }

  @override
  String get leftHandChamps => 'หมวดซ้ายสุดคือตัวดูดเงินหลัก ลองเช็คดูหน่อยไหม';

  @override
  String get smallButFrequent => 'ยอดน้อยแต่จ่ายบ่อย ระวังเงินปลิวแบบไม่รู้ตัวนะ';

  @override
  String get colorMatches => 'สีตรงกับในหน้าแรกเลย จะได้จำง่ายๆ';

  @override
  String get planningNewGoal => 'กำลังตั้งเป้าใหม่? ลองหาหมวดที่พอลดได้โดยไม่ลำบากเกินไปดูสิ';

  @override
  String get eyeingTreatYourself => 'เล็งของชิ้นใหญ่ไว้? ลองดูว่าตรงไหนลดได้บ้างเพื่อให้ได้ของไวขึ้น';

  @override
  String get doubleCheckTagging => 'เช็คให้ชัวร์ว่าจัดหมวดหมู่ถูก อย่าให้มีรายการลึกลับโผล่มา';

  @override
  String get slideHighBar => 'ลองลดกราฟแท่งสูงๆ ลงนิด ด้วยการตั้งลิมิตหรือหาของที่ถูกกว่ามาแทน';

  @override
  String get nonNegotiable => 'ถ้ายอดไหนลดไม่ได้ (เช่น ค่าเช่า) ก็ปรับตัวอื่นเพื่อชดเชยแทน';

  @override
  String get revisitAfterScenario => 'กลับมาเช็คอีกทีหลังจำลองสถานการณ์ เพื่อดูว่าแผนใหม่รอดไหม';

  @override
  String get purpleLineCushion => 'เส้นสีม่วง: เงินเหลือๆ ในแต่ละวัน ถ้าเส้นชี้ขึ้นแปลว่ามาถูกทางแล้ว';

  @override
  String get blueBarsBudget => 'แท่งสีฟ้า: งบที่ตั้งไว้สำหรับวันนั้น';

  @override
  String get redBarsSpent => 'แท่งสีแดง: ยอดที่จ่ายไปจริงๆ';

  @override
  String get lineTrendingUpward => 'เส้นชี้ขึ้น = มีเงินเหลือไปโปะเป้าหมายเก็บเงินได้';

  @override
  String get flatDippingLine => 'เส้นราบหรือดิ่งลง = ได้เวลาเบรกและทบทวนการใช้เงินก้อนใหญ่';

  @override
  String get sharpDrops => 'กราฟดิ่งฮวบมักมาจากรายจ่ายที่ไม่ได้แพลนไว้ ลองแตะดูรายละเอียดสิ';

  @override
  String get lineRisingDays => 'กราฟขึ้นติดกันหลายวัน? ลองแบ่งเงินที่เหลือไปออมหรือโปะหนี้ดูสิ';

  @override
  String get lineDippingWeekend => 'กราฟร่วงหลังปาร์ตี้วันหยุด? ลองลดของจุกจิกในวันถัดๆ ไปเพื่อดึงยอดกลับมา';

  @override
  String get feelStuckRed => 'ทะลุงบตลอด? ลองกลับไปปรับงบในหน้าแรกดูนิดนึงก็เห็นผลแล้ว';

  @override
  String get thirtyDayForecastDesc => 'คาดการณ์จากพฤติกรรมเดือนที่แล้ว เพื่อเดาว่าเดือนหน้าจะใช้เงินประมาณเท่าไหร่ เหมือนพยากรณ์อากาศให้กระเป๋าตังค์';

  @override
  String get greenLineExpected => 'เส้นสีเขียว = รายจ่ายคาดการณ์ ถ้าคุณใช้ชีวิตเหมือนเดือนก่อนเป๊ะ';

  @override
  String get spikesHighlight => 'กราฟพุ่งปรี๊ดบอกให้รู้ว่าสัปดาห์ไหนจะจ่ายหนัก (เช่น ปาร์ตี้วันศุกร์)';

  @override
  String get forecastUpdates => 'ทุกครั้งที่จดรายจ่าย กราฟจะอัปเดตอัตโนมัติ ไม่ต้องกดรีเฟรช';

  @override
  String get spotExpensivePatterns => 'จับทางรายจ่ายก้อนใหญ่ให้ทัน แล้วกันเงินเตรียมไว้ก่อน';

  @override
  String get catchQuieterWeeks => 'เล็งสัปดาห์ที่ใช้เงินน้อยๆ เพื่อเอาเงินไปโปะหนี้หรือเก็บเพิ่ม';

  @override
  String get timeRecurringPayments => 'ใช้กราฟช่วยดูจังหวะจ่ายบิลหรือตัดค่าสมาชิกให้เนียนที่สุด';

  @override
  String get bigSpikeComing => 'เห็นยอดพุ่งมาแต่ไกล? ลองโยกรายจ่ายอื่นไปไว้วันที่เบากว่าแทน';

  @override
  String get forecastDipping => 'กราฟลงสวยๆ? ให้รางวัลตัวเองด้วยการเก็บเงินเพิ่มอีกนิดสิ';

  @override
  String get forecastLooksOff => 'ถ้ากราฟดูเพี้ยนๆ ลองเช็คหมวดหมู่ในหน้าแรกว่าลงผิดหรือเปล่า';

  @override
  String get greenLineTrends => 'เส้นสีเขียวบอกอัตราออมเงิน ถ้าชี้ขึ้นแปลว่าใกล้ถึงเป้าหมายแล้ว';

  @override
  String get lineDipsSignals => 'ถ้าเส้นทิ่มลง แปลว่าอีกไม่กี่เดือนรายจ่ายอาจแซงรายรับ';

  @override
  String get largeGoalsDebts => 'เป้าหมายใหญ่หรือหนี้ก้อนโตจะรวมอยู่ด้วย (ถ้าติดแท็กไว้)';

  @override
  String get upwardSlope => 'กราฟพุ่งขึ้นเหรอ? ฉลองได้เลย! ลองหักเงินไปลงทุนหรือจัดทริปเที่ยวดูไหม';

  @override
  String get flatSlipping => 'เส้นดิ่งลง? ถึงเวลาปรับงบหรือหาทางเพิ่มรายรับแล้วล่ะ';

  @override
  String get watchSeasonalTrends => 'ระวังรายจ่ายตามเทศกาล เปิดเทอม หรือบิลรายปี มันมักจะโผล่มาในนี้ก่อนเพื่อน';

  @override
  String get schedulePaymentIncreases => 'วางแผนโปะหนี้เพิ่มเบาๆ ช่วงที่กราฟกำลังชี้ขึ้น';

  @override
  String get planAheadDips => 'เตรียมรับมือช่วงกราฟตก ด้วยการกันเงินสำรองหรือลดของฟุ่มเฟือย';

  @override
  String get checkProjectionMonthly => 'เข้ามาเช็คกราฟเดือนละครั้ง เพื่อปรับแผนระยะยาวให้เป๊ะและยืดหยุ่น';

  @override
  String get categoryHealthcare => 'สุขภาพและการแพทย์';

  @override
  String get categoryOther => 'อื่นๆ';

  @override
  String get deleteExpense => 'ลบรายจ่าย';

  @override
  String get confirmDeleteExpense => 'คุณแน่ใจหรือไม่ว่าต้องการลบรายจ่ายนี้? ลบแล้วกู้คืนไม่ได้นะ';

  @override
  String get expenseDeletedSuccessfully => 'ลบรายจ่ายสำเร็จ';

  @override
  String get failedToDeleteExpense => 'ลบรายจ่ายไม่สำเร็จ';

  @override
  String get expenseNotFoundOrDeleted => 'ไม่พบรายจ่าย หรือรายจ่ายถูกลบไปแล้ว';

  @override
  String get onlyAdminsAndOwnersCanEditHouseholdSettings => 'เฉพาะแอดมินและเจ้าของเท่านั้นที่แก้การตั้งค่าสเปซได้';

  @override
  String get onlyAdminsAndOwnersCanCreateInvitations => 'เฉพาะแอดมินและเจ้าของเท่านั้นที่สร้างคำเชิญได้';

  @override
  String shareInvitationForHousehold(String groupName) {
    return 'แชร์คำเชิญเข้าสเปซ $groupName';
  }

  @override
  String get shareInvitation => 'แชร์คำเชิญ';

  @override
  String householdCreatedSuccessfully(String groupName) {
    return 'สร้างสเปซ $groupName สำเร็จแล้ว';
  }

  @override
  String householdCreatedSuccessfullyWithQuotes(String groupName) {
    return 'สร้างสเปซ \"$groupName\" สำเร็จแล้ว!';
  }

  @override
  String get invitationLink => 'ลิงก์คำเชิญ';

  @override
  String invitationLinkWithUrl(String inviteUrl) {
    return 'ลิงก์คำเชิญ: $inviteUrl';
  }

  @override
  String get copyInvitationLink => 'คัดลอกลิงก์คำเชิญ';

  @override
  String get copyInvitationLinkToClipboard => 'คัดลอกลิงก์แล้ว';

  @override
  String get shareInvitationLink => 'แชร์ลิงก์คำเชิญ';

  @override
  String get share => 'แชร์';

  @override
  String get closeShareSheet => 'ปิดหน้าต่างแชร์';

  @override
  String get invitationLinkCopiedToClipboard => 'คัดลอกลิงก์คำเชิญแล้ว!';

  @override
  String joinMyHouseholdMessage(String groupName, String inviteUrl) {
    return 'มาเข้าสเปซ \"$groupName\" แล้วจัดการงบด้วยกันใน Moneko เถอะ!\n\n$inviteUrl';
  }

  @override
  String get joinMyHouseholdSubject => 'เข้าสเปซของฉันบน Moneko';

  @override
  String get zeroAmount => '0.00';

  @override
  String get dollarPrefix => '฿ ';

  @override
  String get notificationSettings => 'ตั้งค่าการแจ้งเตือน';

  @override
  String get budgetBoop => 'เตือนเบาๆ';

  @override
  String get getGentleReminder => 'รับการแจ้งเตือนเบาๆ เมื่อใช้งบถึงจุดนี้';

  @override
  String get purrSuasiveNudge => 'เตือนแบบจริงจัง';

  @override
  String get getStrongerNudge => 'รับการเตือนแบบจริงจังเมื่อใช้งบถึงจุดนี้';

  @override
  String get createBudgetButton => 'สร้างงบ';

  @override
  String get daily => 'รายวัน';

  @override
  String get weekly => 'รายสัปดาห์';

  @override
  String get monthly => 'รายเดือน';

  @override
  String get yearly => 'รายปี';

  @override
  String get biweekly => 'ทุก 2 สัปดาห์';

  @override
  String get oneTime => 'ครั้งเดียว';

  @override
  String percentageOfSpending(String percentage) {
    return '$percentage% ของรายจ่าย';
  }

  @override
  String get totalAmount => 'ยอดรวม';

  @override
  String get payer => 'คนจ่าย';

  @override
  String get whoPaid => 'ใครเป็นคนออก?';

  @override
  String get dollarSign => '฿';

  @override
  String get custom => 'กำหนดเอง';

  @override
  String everyXDays(int count) {
    return 'ทุกๆ $count วัน';
  }

  @override
  String everyXWeeks(int count) {
    return 'ทุกๆ $count สัปดาห์';
  }

  @override
  String get every2Weeks => 'ทุกๆ 2 สัปดาห์';

  @override
  String everyXMonths(int count) {
    return 'ทุกๆ $count เดือน';
  }

  @override
  String everyXYears(int count) {
    return 'ทุกๆ $count ปี';
  }

  @override
  String get householdBudgetType => 'งบสเปซ';

  @override
  String get personalBudgetType => 'งบส่วนตัว';

  @override
  String joinHouseholdName(String householdName) {
    return 'เข้าร่วม \"$householdName\"';
  }

  @override
  String householdPreview(String householdName, String inviterEmail) {
    return '$householdName • เชิญโดย $inviterEmail';
  }

  @override
  String invitedBy(String inviterEmail) {
    return 'เชิญโดย $inviterEmail';
  }

  @override
  String invitationExpiresSoon(String formattedDate) {
    return 'คำเชิญจะหมดอายุในอีก $formattedDate';
  }

  @override
  String get invitationValidUntilLabel => 'คำเชิญใช้ได้จนถึง';

  @override
  String get personalMessageFromInviter => 'ข้อความส่วนตัวจากผู้เชิญ';

  @override
  String get messageFromInviter => 'ข้อความจากผู้เชิญ';

  @override
  String get joiningHousehold => 'กำลังเข้าร่วมสเปซ...';

  @override
  String errorWithMessage(String errorMessage) {
    return 'ข้อผิดพลาด: $errorMessage';
  }

  @override
  String get anUnexpectedErrorOccurred => 'เกิดข้อผิดพลาดที่ไม่คาดคิด';

  @override
  String get invalidInvitationLinkFormat => 'รูปแบบลิงก์คำเชิญไม่ถูกต้อง';

  @override
  String get invalidOrExpiredInvitation => 'คำเชิญไม่ถูกต้องหรือหมดอายุแล้ว';

  @override
  String get tomorrow => 'พรุ่งนี้';

  @override
  String inDays(int days) {
    return 'ในอีก $days วัน';
  }

  @override
  String get january => 'ม.ค.';

  @override
  String get february => 'ก.พ.';

  @override
  String get march => 'มี.ค.';

  @override
  String get april => 'เม.ย.';

  @override
  String get may => 'พ.ค.';

  @override
  String get june => 'มิ.ย.';

  @override
  String get july => 'ก.ค.';

  @override
  String get august => 'ส.ค.';

  @override
  String get september => 'ก.ย.';

  @override
  String get october => 'ต.ค.';

  @override
  String get november => 'พ.ย.';

  @override
  String get december => 'ธ.ค.';

  @override
  String remindUser(String name) {
    return 'เตือน $name';
  }

  @override
  String get sendFriendlySpendingReminder => 'ส่งข้อความสะกิดเตือนการใช้เงิน';

  @override
  String get addMessageOptional => 'เพิ่มข้อความ (ไม่บังคับ)';

  @override
  String get messageHintExample => 'เช่น \"กระเป๋าตังค์ร้องไห้แล้ว พักก่อน!\"';

  @override
  String get sendReminder => 'ส่งการเตือน';

  @override
  String pleaseWait24HoursBeforeSendingAnotherReminder(String name) {
    return 'รอ 24 ชั่วโมงก่อนส่งข้อความเตือนให้ $name อีกครั้งนะ';
  }

  @override
  String reminderSentToName(String name) {
    return 'ส่งข้อความเตือนให้ $name แล้ว! 🔔';
  }

  @override
  String get failedToSendReminderTryAgain => 'ส่งข้อความเตือนไม่สำเร็จ ลองใหม่อีกครั้ง';

  @override
  String get income => 'รายรับ';

  @override
  String get addIncome => 'เพิ่มรายรับ';

  @override
  String get incomeAdded => 'เพิ่มรายรับสำเร็จ';

  @override
  String get incomeSaved => 'บันทึกรายรับแล้ว';

  @override
  String get incomeSavedAndShared => 'บันทึกและแชร์รายรับแล้ว';

  @override
  String get noIncome => 'ยังไม่มีรายรับ';

  @override
  String get noIncomeDescription => 'บันทึกรายรับของคุณเพื่อเช็คสุขภาพการเงินของสเปซ';

  @override
  String get totalIncome => 'รวมรายรับ';

  @override
  String get monthToDate => 'ยอดเดือนนี้';

  @override
  String get yearToDate => 'ยอดปีนี้';

  @override
  String get failedToLoadIncome => 'โหลดข้อมูลรายรับไม่สำเร็จ';

  @override
  String get incomeAcknowledged => 'รับทราบแล้ว';

  @override
  String get acknowledge => 'รับทราบ';

  @override
  String get acknowledged => 'รับทราบแล้ว';

  @override
  String get source => 'แหล่งที่มา';

  @override
  String get sourceHint => 'เช่น ชื่อบริษัท, ลูกค้า';

  @override
  String get me => 'ฉัน';

  @override
  String get partner => 'แฟน/พาร์ทเนอร์';

  @override
  String get privacyScope => 'ความเป็นส่วนตัว';

  @override
  String get privacyFull => 'รายละเอียดทั้งหมด';

  @override
  String get privacyBalancesOnly => 'ดูแค่ยอดรวม';

  @override
  String get privacyPrivate => 'ส่วนตัว';

  @override
  String get privacyFullExplanation => 'พาร์ทเนอร์จะเห็นยอดทั้งหมด แหล่งที่มา และโน้ตที่คุณพิมพ์ไว้';

  @override
  String get privacyBalancesOnlyExplanation => 'พาร์ทเนอร์จะเห็นแค่ยอดรวมเท่านั้น ไม่เห็นว่ามาจากไหนหรือโน้ตอะไร';

  @override
  String get privacyPrivateExplanation => 'คุณเห็นคนเดียว ยอดจะถูกบวกในกองกลาง แต่พาร์ทเนอร์จะไม่เห็นเลย';

  @override
  String get incomeSalary => 'เงินเดือน';

  @override
  String get incomeFreelance => 'ฟรีแลนซ์';

  @override
  String get incomeInvestment => 'การลงทุน';

  @override
  String get incomeRefund => 'เงินคืน';

  @override
  String get incomeGift => 'ของขวัญ';

  @override
  String get incomeBonus => 'โบนัส';

  @override
  String get incomeRental => 'ค่าเช่า';

  @override
  String get incomeOther => 'อื่นๆ';

  @override
  String get days => 'วัน';

  @override
  String get hours => 'ชั่วโมง';

  @override
  String get goals => 'เป้าหมาย';

  @override
  String get createGoal => 'สร้างเป้าหมาย';

  @override
  String get goalCreated => 'สร้างเป้าหมายสำเร็จ';

  @override
  String get goalTitle => 'ชื่อเป้าหมาย';

  @override
  String get enterGoalTitle => 'ระบุชื่อเป้าหมาย';

  @override
  String get pleaseEnterTitle => 'โปรดระบุชื่อ';

  @override
  String get pleaseEnterAmount => 'โปรดยอดเงิน';

  @override
  String get invalidAmount => 'โปรดระบุยอดเงินให้ถูกต้อง (มากกว่า 0)';

  @override
  String get targetAmount => 'ยอดเป้าหมาย';

  @override
  String get currentAmount => 'ยอดปัจจุบัน';

  @override
  String get targetDate => 'เป้าหมายวันที่';

  @override
  String get description => 'รายละเอียด';

  @override
  String get descriptionHint => 'โน้ตเพิ่มเติม (ไม่บังคับ)';

  @override
  String get savings => 'เก็บเงิน';

  @override
  String get paydown => 'โปะหนี้';

  @override
  String get all => 'ทั้งหมด';

  @override
  String get completed => 'สำเร็จแล้ว';

  @override
  String get offTrack => 'ช้ากว่าเป้า';

  @override
  String get onTrack => 'ตามเป้า';

  @override
  String get complete => 'เสร็จสิ้น';

  @override
  String get overallProgress => 'ความคืบหน้าโดยรวม';

  @override
  String get totalGoals => 'เป้าหมายทั้งหมด';

  @override
  String get noGoals => 'ยังไม่มีเป้าหมาย ลองสร้างเป้าหมายแรกดูสิ!';

  @override
  String get noSavingsGoals => 'ยังไม่มีเป้าหมายเก็บเงิน ลองสร้างสักอันดูสิ!';

  @override
  String get noPaydownGoals => 'ยังไม่มีเป้าหมายโปะหนี้ ลองสร้างสักอันดูสิ!';

  @override
  String get goalAcknowledged => 'รับทราบเป้าหมายแล้ว';

  @override
  String get balancesOnly => 'ดูแค่ยอดรวม';

  @override
  String get contribution => 'ยอดสมทบ';

  @override
  String get withdrawal => 'ถอนเงิน';

  @override
  String get interest => 'ดอกเบี้ย';

  @override
  String get adjustment => 'ปรับยอด';

  @override
  String get addContribution => 'เพิ่มยอดสมทบ';

  @override
  String get contributionAmount => 'ยอดสมทบ';

  @override
  String get contributionType => 'ประเภท';

  @override
  String get contributionAdded => 'เพิ่มยอดสมทบสำเร็จ';

  @override
  String get pleaseSelectCategory => 'โปรดเลือกหมวดหมู่';

  @override
  String get userNotAuthenticated => 'ผู้ใช้ยังไม่ได้ยืนยันตัวตน';

  @override
  String get recurringExpenseUpdatedSuccessfully => 'อัปเดตรายจ่ายประจำสำเร็จ';

  @override
  String get recurringExpenseAddedSuccessfully => 'เพิ่มรายจ่ายประจำสำเร็จ';

  @override
  String get recurringIncomeUpdatedSuccessfully => 'อัปเดตรายรับประจำสำเร็จ';

  @override
  String get recurringIncomeAddedSuccessfully => 'เพิ่มรายรับประจำสำเร็จ';

  @override
  String get failedToUpdateRecurringExpense => 'อัปเดตรายจ่ายประจำไม่สำเร็จ';

  @override
  String get failedToAddRecurringExpense => 'เพิ่มรายจ่ายประจำไม่สำเร็จ';

  @override
  String get failedToUpdateRecurringIncome => 'อัปเดตรายรับประจำไม่สำเร็จ';

  @override
  String get failedToAddRecurringIncome => 'เพิ่มรายรับประจำไม่สำเร็จ';

  @override
  String get editRecurringExpense => 'แก้ไขรายจ่ายประจำ';

  @override
  String get editRecurringIncome => 'แก้ไขรายรับประจำ';

  @override
  String get addRecurringExpense => 'เพิ่มรายจ่ายประจำ';

  @override
  String get addRecurringIncome => 'เพิ่มรายรับประจำ';

  @override
  String get selectCategory => 'เลือกหมวดหมู่';

  @override
  String get frequency => 'ความถี่';

  @override
  String get startDate => 'วันเริ่ม';

  @override
  String get setEndDate => 'กำหนดวันจบ';

  @override
  String get endDate => 'วันจบ';

  @override
  String get selectEndDate => 'เลือกวันจบ';

  @override
  String get descriptionOptional => 'รายละเอียด (ไม่บังคับ)';

  @override
  String get sourceOptional => 'แหล่งที่มา (ไม่บังคับ)';

  @override
  String get companyNameClientNameExample => 'เช่น ชื่อบริษัท, ลูกค้า';

  @override
  String get setReminder => 'ตั้งเตือน';

  @override
  String get updateRecurringTransaction => 'อัปเดตรายการประจำ';

  @override
  String get addRecurringTransaction => 'เพิ่มรายการประจำ';

  @override
  String youWillBeNotifiedBeforeEachOccurrence(int value, String unit) {
    String _temp0 = intl.Intl.pluralLogic(
      value,
      locale: localeName,
      other: '$value ชั่วโมง',
    );
    String _temp1 = intl.Intl.pluralLogic(
      value,
      locale: localeName,
      other: '$value วัน',
    );
    String _temp2 = intl.Intl.selectLogic(
      unit,
      {
        'hours': '$_temp0',
        'other': '$_temp1',
      },
    );
    return 'จะแจ้งเตือนล่วงหน้า $_temp2 ทุกครั้ง';
  }

  @override
  String get addReminder => 'เพิ่มการตั้งเตือน';

  @override
  String get ended => 'จบแล้ว';

  @override
  String get noRecurringExpenses => 'ไม่มีรายจ่ายประจำ';

  @override
  String get noRecurringIncome => 'ไม่มีรายรับประจำ';

  @override
  String get setupAutomaticExpenseTracking => 'ตั้งระบบจดอัตโนมัติสำหรับค่ารายเดือน บิลต่างๆ หรือรายจ่ายประจำ';

  @override
  String get setupAutomaticIncomeTracking => 'ตั้งระบบจดอัตโนมัติสำหรับเงินเดือน ฟรีแลนซ์ และรายได้ประจำ';

  @override
  String get confirmIncome => 'ยืนยันรายรับ';

  @override
  String get saveIncome => 'บันทึกรายรับ';

  @override
  String get addReceiptPhoto => 'เพิ่มรูปใบเสร็จ';

  @override
  String get receiptPhotoUploadFailed => 'อัปโหลดรูปไม่สำเร็จ จึงยังไม่มีการบันทึกข้อมูล ตรวจสอบการเชื่อมต่อแล้วลองอีกครั้ง หรือใช้รูปอื่น';

  @override
  String get tapToTakePhoto => 'แตะเพื่อถ่ายรูปใบเสร็จของคุณ';

  @override
  String get atLeastOneMember => 'ต้องรวมสมาชิกอย่างน้อย 1 คน';

  @override
  String get memberMustHaveShare => 'สมาชิกอย่างน้อย 1 คนต้องมีส่วนแบ่งมากกว่า 0';

  @override
  String get monthOverMonthSpending => 'เทียบรายจ่ายกับเดือนก่อน';

  @override
  String get last3Months => '3 เดือนที่ผ่านมา';

  @override
  String get breakdown => 'สัดส่วน';

  @override
  String get noOutstandingItems => 'ไม่มียอดค้าง';

  @override
  String get theyOweYou => 'เขาต้องจ่ายคุณ';

  @override
  String get expressNetting => 'เคลียร์ยอดรวบตึง';

  @override
  String get detailedSettlement => 'เคลียร์ทีละรายการ';

  @override
  String get expressNettingHint => 'กดยืนยันเพื่อเคลียร์ยอดค้างทั้งหมดที่มีกับคนนี้แบบรวดเดียว';

  @override
  String get settle => 'เคลียร์บิล';

  @override
  String get confirmSettlement => 'ยืนยันเคลียร์บิล';

  @override
  String get confirmSettlementMessage => 'การกดเคลียร์ถือเป็นการล้างยอดค้างทั้งหมดกับคนนี้';

  @override
  String get pleaseSelectMember => 'โปรดเลือกสมาชิก';

  @override
  String get settlementCompleted => 'เคลียร์บิลสำเร็จแล้ว';

  @override
  String get nothingToSettle => 'ไม่มีอะไรต้องเคลียร์';

  @override
  String get expense => 'รายจ่าย';

  @override
  String get settlement => 'ประวัติเคลียร์บิล';

  @override
  String get suggestedNetTransfers => 'แนะนำวิธีโอนรวบตึง';

  @override
  String get detailedPairwiseDues => 'รายละเอียดค้างจ่ายแต่ละคน';

  @override
  String get outstanding => 'ยอดค้าง';

  @override
  String get youAreOwedBy => 'จะได้เงินจาก';

  @override
  String get noOutstandingAmounts => 'ไม่มียอดค้าง';

  @override
  String get groupFairnessTitle => 'สมดุลการจ่าย';

  @override
  String get groupFairness => 'สมดุลของสเปซ';

  @override
  String get groupFairnessExplanation => 'แสดงสัดส่วนการออกเงินว่าแฟร์แค่ไหน ถ้า 100% คือทุกคนออกพอๆ กัน';

  @override
  String get noMemberDataYet => 'ยังไม่มีข้อมูลสมาชิก';

  @override
  String evenShare(String amount) {
    return 'หารเท่ากัน: $amount';
  }

  @override
  String get viewHousehold => 'ดูสเปซ';

  @override
  String get invalidInvitationMissingInfo => 'คำเชิญไม่ถูกต้อง: ไม่มีข้อมูลสเปซ';

  @override
  String joinedHouseholdWithName(String name) {
    return 'เข้าสเปซ $name แล้ว!';
  }

  @override
  String get joinedHousehold => 'เข้าสเปซแล้ว!';

  @override
  String get errorLoadingSplits => 'โหลดรายการหารบิลไม่สำเร็จ';

  @override
  String get markAsSettled => 'กดว่าจ่ายแล้ว';

  @override
  String get splitDetails => 'รายละเอียดการหารบิล';

  @override
  String get equalSplit => 'หารเท่ากัน';

  @override
  String get noSharedBudgetsYet => 'ยังไม่มีงบกองกลาง';

  @override
  String get whoCanSeeThisExpense => 'ใครเห็นรายจ่ายนี้ได้บ้าง?';

  @override
  String get onlyVisibleToYou => 'เฉพาะคุณ';

  @override
  String get chooseSpecificMembers => 'เลือกเฉพาะบางคน';

  @override
  String get selectMembers => 'เลือกสมาชิก';

  @override
  String get noMembersFound => 'ไม่พบสมาชิก';

  @override
  String membersSelectedCount(int count) {
    return 'เลือกไว้ $count คน';
  }

  @override
  String get noSplitsYet => 'ยังไม่มีรายการหารบิล';

  @override
  String get startSplittingExpensesWithYourHousehold => 'เริ่มหารบิลกับคนในสเปซของคุณ';

  @override
  String minutesAgoShort(int count) {
    return '$count นาทีที่แล้ว';
  }

  @override
  String hoursAgoShort(int count) {
    return '$count ชม. ที่แล้ว';
  }

  @override
  String daysAgoShort(int count) {
    return '$count วันที่แล้ว';
  }

  @override
  String weeksAgoShort(int count) {
    return '$count สัปดาห์ที่แล้ว';
  }

  @override
  String get errorLoadingActivity => 'โหลดความเคลื่อนไหวไม่สำเร็จ';

  @override
  String get noRecentActivity => 'ไม่มีความเคลื่อนไหวล่าสุด';

  @override
  String get viewAllExpenses => 'ดูรายจ่ายทั้งหมด';

  @override
  String get noPendingSplits => 'ไม่มีบิลรอหาร';

  @override
  String get pendingSettlement => 'รอเคลียร์บิล';

  @override
  String get youreIn => 'เข้ามาแล้ว! 🎉';

  @override
  String get invitationError => 'ลิงก์คำเชิญมีปัญหา';

  @override
  String get processingInvitation => 'กำลังตรวจสอบคำเชิญ...';

  @override
  String get noHouseholdsAvailableCreateOrJoin => 'ยังไม่มีสเปซ ลองสร้างหรือเข้าร่วมดูก่อนนะ';

  @override
  String get selectHousehold => 'เลือกสเปซ';

  @override
  String get yourPockets => 'พ็อกเก็ตของคุณ';

  @override
  String get editPocket => 'แก้ไขพ็อกเก็ต';

  @override
  String get addPocket => 'เพิ่มพ็อกเก็ต';

  @override
  String get pockets => 'พ็อกเก็ต (ซองเงิน)';

  @override
  String get pocketNameLabel => 'ชื่อพ็อกเก็ต';

  @override
  String get pocketNamePlaceholder => 'ชื่อพ็อกเก็ต';

  @override
  String get thisPocketFallback => 'พ็อกเก็ตนี้';

  @override
  String get pleaseEnterPocketName => 'โปรดตั้งชื่อพ็อกเก็ต';

  @override
  String get pleaseEnterPocketPercentage => 'โปรดระบุเปอร์เซ็นต์';

  @override
  String get pleaseEnterValidPocketPercentage => 'โปรดระบุเปอร์เซ็นต์ (0-100)';

  @override
  String get pleaseSelectHouseholdFirst => 'โปรดเลือกสเปซก่อน';

  @override
  String get pleaseSetMonthlyBudgetFirst => 'โปรดตั้งงบรายเดือนก่อน';

  @override
  String get pocketAllocationLabel => 'แบ่งงบมา';

  @override
  String get pocketCategoriesLabel => 'หมวดหมู่';

  @override
  String get tapToSelectCategories => 'แตะเพื่อเลือกหมวดหมู่';

  @override
  String get pocketColorLabel => 'สี';

  @override
  String get pocketIconLabel => 'ไอคอน';

  @override
  String get budgetExceededByLabel => 'เกินงบมาแล้ว';

  @override
  String get pocketDeleteTitle => 'ลบพ็อกเก็ต?';

  @override
  String get pocketDeleteMessage => 'ลบพ็อกเก็ตนี้รวมถึงหมวดหมู่ที่ผูกไว้ แต่รายจ่ายจะยังอยู่ครบนะ';

  @override
  String get pocketDeleted => 'ลบพ็อกเก็ตแล้ว';

  @override
  String get failedToDeletePocket => 'ลบพ็อกเก็ตไม่สำเร็จ';

  @override
  String get budgetImpactTitle => 'ผลกระทบต่องบ';

  @override
  String get budgetBalanced => 'ลงตัว';

  @override
  String get remainingLabel => 'คงเหลือ';

  @override
  String get pocketSegmentLabel => 'พ็อกเก็ต';

  @override
  String get thisPocketSegmentLabel => 'พ็อกเก็ตนี้';

  @override
  String get pocketNotFoundAppBar => 'ไม่พบพ็อกเก็ต';

  @override
  String get pocketNotFoundTitle => 'ไม่พบพ็อกเก็ต';

  @override
  String get pocketNotFoundMessage => 'พ็อกเก็ตนี้อาจถูกลบไปแล้ว';

  @override
  String get goBack => 'กลับ';

  @override
  String get monthlyBudgetLabel => 'งบรายเดือน';

  @override
  String get keyInsightsTitle => 'ข้อมูลสำคัญ';

  @override
  String get spentThisMonthLabel => 'จ่ายไปเดือนนี้';

  @override
  String get avgDailySpendLabel => 'เฉลี่ยต่อวัน';

  @override
  String get pocketAllowanceLabel => 'งบที่ใช้ได้';

  @override
  String get dailyTrendTitle => 'เทรนด์รายวัน';

  @override
  String get past30DaysLabel => '30 วันที่ผ่านมา';

  @override
  String get noTransactionsYet => 'ยังไม่มีรายการ';

  @override
  String get unallocatedSpendLabel => 'รายจ่ายที่ไม่ได้เข้าพ็อกเก็ต';

  @override
  String get unallocatedBannerDescription => 'มีบางรายการที่ยังไม่ได้จับใส่พ็อกเก็ตไหนเลย';

  @override
  String get uncategorizedSpendingTitle => 'รายจ่ายนอกพ็อกเก็ต';

  @override
  String get uncategorizedSpendingDescription => 'หมวดหมู่พวกนี้ยังไม่ผูกกับพ็อกเก็ตไหนเลย ลองจับคู่ดูจะได้ตามงบได้ง่ายๆ';

  @override
  String get noDetailedExpensesFound => 'ไม่มีรายละเอียดรายจ่ายในหมวดนี้';

  @override
  String get setMonthlyBudgetTitle => 'ตั้งงบรายเดือน';

  @override
  String get newPocketTitle => 'พ็อกเก็ตใหม่';

  @override
  String get ofSpendingLabel => 'ของรายจ่าย';

  @override
  String get viewOptionsTitle => 'มุมมอง';

  @override
  String get envelopeModeTitle => 'โหมดแบ่งซองเงิน';

  @override
  String get envelopeModeDescription => 'แบ่งงบรายเดือนออกเป็นซองๆ (พ็อกเก็ต)';

  @override
  String get howItWorksTitle => 'มันทำงานยังไง?';

  @override
  String get allocateYourIncomeTitle => 'แบ่งเงินของคุณ';

  @override
  String get allocateYourIncomeDescription => 'แบ่งงบรายเดือนเป็นซองๆ (พ็อกเก็ต)';

  @override
  String get trackSpendingTitle => 'ตามติดรายจ่าย';

  @override
  String get trackSpendingDescription => 'เช็คได้เลยว่าพ็อกเก็ตไหนเหลือเงินเท่าไหร่';

  @override
  String get avoidOverspendingTitle => 'กันงบบานปลาย';

  @override
  String get avoidOverspendingDescription => 'เตือนทันทีเมื่อเงินในพ็อกเก็ตใกล้หมดหรือทะลุงบ';

  @override
  String get youveGotPaychecksIncomingAndBillsToPay => 'คุณมีรายรับและบิลที่รอจ่ายอยู่';

  @override
  String get notifyMeDaysBefore => 'เตือนล่วงหน้า 3 วัน';

  @override
  String get upcomingPaychecks => 'รายรับที่กำลังจะเข้า';

  @override
  String get paycheckFromWork => 'เงินเดือนเข้า';

  @override
  String get freelanceProject => 'ค่าจ้างฟรีแลนซ์';

  @override
  String get upcomingBills => 'บิลที่ใกล้ดิว';

  @override
  String get rentPayment => 'ค่าเช่า';

  @override
  String get electricityBill => 'ค่าไฟ';

  @override
  String get comingInNextPhase => 'เจอกันเวอร์ชันหน้า';

  @override
  String get thisFeatureIsUnderDevelopment => 'ฟีเจอร์นี้กำลังพัฒนานะ';

  @override
  String get impersonateUser => 'จำลองผู้ใช้ (Impersonate)';

  @override
  String get pleaseEnterAnEmailAddress => 'โปรดระบุอีเมล';

  @override
  String get failedToImpersonateUserPleaseCheckTheEmailAndTryAgain => 'จำลองผู้ใช้ไม่สำเร็จ โปรดตรวจสอบอีเมลแล้วลองใหม่';

  @override
  String get enterTheEmailAddressOfTheUserYouWantToImpersonate => 'กรอกอีเมลของผู้ใช้ที่คุณต้องการจำลองการใช้งาน:';

  @override
  String get userEmail => 'อีเมลผู้ใช้';

  @override
  String get youWillSeeDataFromThisUsersPerspectiveWithoutLoggingInAsThem => 'คุณจะเห็นข้อมูลจากมุมมองของผู้ใช้นี้โดยไม่ต้องเข้าสู่ระบบด้วยรหัสผ่านของพวกเขา';

  @override
  String get start => 'เริ่มเลย';

  @override
  String get ethereumEvm => 'Ethereum (EVM)';

  @override
  String get useMetaMaskRainbowBraveEtc => 'ใช้ MetaMask, Rainbow, Brave ฯลฯ';

  @override
  String get solana => 'Solana';

  @override
  String get usePhantomSolflareBackpackEtc => 'ใช้ Phantom, Solflare, Backpack ฯลฯ';

  @override
  String get select => 'เลือก';

  @override
  String get color => 'สี';

  @override
  String get done => 'เสร็จสิ้น';

  @override
  String get moneko => 'Moneko';

  @override
  String get allowance => 'งบใช้ได้';

  @override
  String get updateNow => 'อัปเดตเลย';

  @override
  String get pocketNotFound => 'ไม่พบพ็อกเก็ต';

  @override
  String get pocketNotFoundDescription => 'พ็อกเก็ตที่คุณค้นหาไม่มีอยู่หรือถูกลบไปแล้ว';

  @override
  String get monthlyBudget => 'งบรายเดือน';

  @override
  String get keyInsights => 'ข้อมูลสำคัญ';

  @override
  String get dailyTrend => 'เทรนด์รายวัน';

  @override
  String get past30Days => '30 วันที่ผ่านมา';

  @override
  String get assignToPocket => 'ใส่พ็อกเก็ต';

  @override
  String get groceries => 'ของใช้ในบ้าน';

  @override
  String get foodAndDrinks => 'อาหารและเครื่องดื่ม';

  @override
  String get restaurants => 'ร้านอาหาร';

  @override
  String get takeoutAndDelivery => 'สั่งอาหารและเดลิเวอรี่';

  @override
  String get cofeeAndTea => 'ชาและกาแฟ';

  @override
  String get snacks => 'ขนมและของว่าง';

  @override
  String get householdSupplies => 'ของใช้ในกลุ่ม';

  @override
  String get cleaningSupplies => 'อุปกรณ์ทำความสะอาด';

  @override
  String get homeRepairs => 'ซ่อมแซมบ้าน';

  @override
  String get homeServices => 'บริการดูแลบ้าน';

  @override
  String get furniture => 'เฟอร์นิเจอร์';

  @override
  String get appliances => 'เครื่องใช้ไฟฟ้า';

  @override
  String get homeDecor => 'ตกแต่งบ้าน';

  @override
  String get rent => 'ค่าเช่า';

  @override
  String get mortgage => 'สินเชื่อบ้าน';

  @override
  String get electricity => 'ค่าไฟ';

  @override
  String get water => 'ค่าน้ำ';

  @override
  String get heatingAndGas => 'ค่าแก๊สและทำความร้อน';

  @override
  String get internet => 'ค่าอินเทอร์เน็ต';

  @override
  String get phoneBill => 'ค่าโทรศัพท์';

  @override
  String get trashAndRecycling => 'ค่าขยะและรีไซเคิล';

  @override
  String get homeSecurity => 'ระบบรักษาความปลอดภัย';

  @override
  String get laundyDryCleaning => 'ซักรีด/ซักแห้ง';

  @override
  String get movingCosts => 'ค่าขนย้าย';

  @override
  String get storage => 'ค่าเช่าที่เก็บของ';

  @override
  String get clothingAndShoes => 'เสื้อผ้าและรองเท้า';

  @override
  String get publicTransport => 'ขนส่งสาธารณะ';

  @override
  String get taxiAndRideApps => 'แท็กซี่และเรียกรถ';

  @override
  String get fuelOrGas => 'ค่าน้ำมัน';

  @override
  String get parking => 'ค่าที่จอดรถ';

  @override
  String get tolls => 'ค่าทางด่วน';

  @override
  String get carRepairs => 'ซ่อมรถ';

  @override
  String get carInsurance => 'ประกันรถยนต์';

  @override
  String get carParts => 'อะไหล่รถ';

  @override
  String get carRental => 'เช่ารถ';

  @override
  String get bikeOrScooter => 'จักรยาน/สกู๊ตเตอร์';

  @override
  String get travel => 'ท่องเที่ยว';

  @override
  String get flights => 'เที่ยวบิน';

  @override
  String get hotels => 'โรงแรม';

  @override
  String get travelInsurance => 'ประกันการเดินทาง';

  @override
  String get travelActivities => 'กิจกรรมท่องเที่ยว';

  @override
  String get luggageAndTravelGear => 'กระเป๋าและอุปกรณ์เดินทาง';

  @override
  String get passportVisaFees => 'ค่าพาสปอร์ตและวีซ่า';

  @override
  String get medicalCare => 'การรักษาพยาบาล';

  @override
  String get pharmacy => 'ร้านขายยา';

  @override
  String get dentalCare => 'ทำฟัน';

  @override
  String get eyeCare => 'ดูแลสายตา';

  @override
  String get mentalHealth => 'สุขภาพจิต';

  @override
  String get therapy => 'บำบัด';

  @override
  String get fitnessGym => 'ฟิตเนส/ยิม';

  @override
  String get sportsExercise => 'กีฬาและออกกำลังกาย';

  @override
  String get supplements => 'อาหารเสริม';

  @override
  String get personalCare => 'ของใช้ส่วนตัว';

  @override
  String get beautyCosmetics => 'ความงามและเครื่องสำอาง';

  @override
  String get spaMassage => 'สปาและนวด';

  @override
  String get childcare => 'ดูแลเด็ก';

  @override
  String get schoolSupplies => 'อุปกรณ์การเรียน';

  @override
  String get kidsActivities => 'กิจกรรมเด็ก';

  @override
  String get kidsClothing => 'เสื้อผ้าเด็ก';

  @override
  String get toysGames => 'ของเล่นและเกม';

  @override
  String get babySupplies => 'ของใช้ทารก';

  @override
  String get petFood => 'อาหารสัตว์';

  @override
  String get petTreats => 'ขนมสัตว์เลี้ยง';

  @override
  String get vetVisits => 'หาหมอสัตว์';

  @override
  String get petMedicine => 'ยาสัตว์';

  @override
  String get petGrooming => 'อาบน้ำตัดขนสัตว์';

  @override
  String get petSupplies => 'ของใช้สัตว์เลี้ยง';

  @override
  String get petInsurance => 'ประกันสัตว์เลี้ยง';

  @override
  String get petBoardingSitting => 'ฝากเลี้ยงสัตว์';

  @override
  String get workSupplies => 'อุปกรณ์ทำงาน';

  @override
  String get homeOffice => 'โฮมออฟฟิศ';

  @override
  String get softwareTools => 'ซอฟต์แวร์/เครื่องมือ';

  @override
  String get cloudStorage => 'พื้นที่เก็บข้อมูลคลาวด์';

  @override
  String get coursesClasses => 'คอร์สเรียน';

  @override
  String get booksStudyMaterials => 'หนังสือ/สื่อการเรียน';

  @override
  String get examsCertificates => 'ค่าสอบและใบรับรอง';

  @override
  String get coworkingSpace => 'พื้นที่ทำงาน Co-working';

  @override
  String get professionalServices => 'บริการระดับมืออาชีพ';

  @override
  String get businessExpenses => 'ค่าใช้จ่ายทางธุรกิจ';

  @override
  String get adsMarketing => 'โฆษณาและการตลาด';

  @override
  String get licensingFees => 'ค่าใบอนุญาตและธรรมเนียม';

  @override
  String get moviesShows => 'ดูหนัง/ซีรีส์';

  @override
  String get musicStreaming => 'สตรีมมิ่งเพลง';

  @override
  String get gamesApps => 'เกมและแอป';

  @override
  String get hobbies => 'งานอดิเรก';

  @override
  String get craftsArt => 'งานคราฟต์และศิลปะ';

  @override
  String get sportsClubs => 'สโมสรกีฬา';

  @override
  String get concertsEvents => 'คอนเสิร์ตและอีเวนต์';

  @override
  String get barsDrinks => 'บาร์และเครื่องดื่ม';

  @override
  String get dating => 'เดท';

  @override
  String get partiesHosting => 'ปาร์ตี้/จัดงาน';

  @override
  String get gifts => 'ของขวัญ';

  @override
  String get charity => 'บริจาค';

  @override
  String get collectibles => 'ของสะสม';

  @override
  String get salary => 'เงินเดือน';

  @override
  String get bonus => 'โบนัส';

  @override
  String get tips => 'ทิป';

  @override
  String get freelanceIncome => 'รายได้ฟรีแลนซ์';

  @override
  String get rentalIncome => 'รายได้ค่าเช่า';

  @override
  String get interestIncome => 'ดอกเบี้ยรับ';

  @override
  String get cashback => 'เงินคืน';

  @override
  String get pension => 'เงินบำนาญ';

  @override
  String get refunds => 'เงินคืน';

  @override
  String get transfers => 'โอนเงิน';

  @override
  String get investments => 'การลงทุน';

  @override
  String get loanPayments => 'จ่ายเงินกู้';

  @override
  String get debtPayments => 'จ่ายหนี้';

  @override
  String get bankFees => 'ค่าธรรมเนียมธนาคาร';

  @override
  String get taxes => 'ภาษี';

  @override
  String get fines => 'ค่าปรับ';

  @override
  String get governmentServices => 'บริการภาครัฐ';

  @override
  String get postDelivery => 'ไปรษณีย์/ส่งของ';

  @override
  String get religiousSpiritual => 'ศาสนาและจิตวิญญาณ';

  @override
  String get communityEvents => 'กิจกรรมชุมชน';

  @override
  String get environmentalGreen => 'สิ่งแวดล้อม/รักษ์โลก';

  @override
  String get miscellaneous => 'จิปาถะ';

  @override
  String get other => 'อื่นๆ';

  @override
  String get uncategorized => 'ไม่ได้จัดหมวดหมู่';

  @override
  String get ok => 'ตกลง';

  @override
  String get attention => 'โปรดทราบ';

  @override
  String get configureWidget => 'ตั้งค่าวิดเจ็ต';

  @override
  String get viewMode => 'รูปแบบ';

  @override
  String get compactView => 'กะทัดรัด';

  @override
  String get expandedView => 'ขยาย';

  @override
  String get viewModeMini => 'จิ๋ว';

  @override
  String get viewModeWide => 'กว้าง';

  @override
  String get viewModeFull => 'เต็มจอ';

  @override
  String get viewModeCompact => 'กะทัดรัด';

  @override
  String get selectCategoriesMultiple => 'เลือกหมวดหมู่ (เลือกได้หลายอัน)';

  @override
  String get settlingWith => 'เคลียร์บิลกับ';

  @override
  String get offsetByWhatTheyOweYou => 'หักลบกับที่เขาต้องจ่ายคุณ';

  @override
  String get owesYou => 'ต้องจ่ายคุณ';

  @override
  String get viewHistory => 'ดูประวัติ';

  @override
  String get editWidgets => 'แก้ไขวิดเจ็ต';

  @override
  String get settlementsWillAppearHere => 'ประวัติการเคลียร์บิลจะมาอยู่ตรงนี้';

  @override
  String get totalSettled => 'ยอดที่เคลียร์แล้ว';

  @override
  String get settlements => 'เคลียร์บิล';

  @override
  String get items => 'รายการ';

  @override
  String get settledSuccessfully => 'เคลียร์บิลสำเร็จ';

  @override
  String get from => 'จาก';

  @override
  String get to => 'ถึง';

  @override
  String get notYetSplitBanner => 'รายจ่ายนี้ยังไม่ได้หาร ตั้งค่าการหารบิลด้านล่างเลย';

  @override
  String get incomeNotYetSplitBanner => 'รายรับนี้ยังไม่ได้หาร ตั้งค่าการหารด้านล่างเลย';

  @override
  String get whoReceived => 'ใครเป็นคนรับ?';

  @override
  String get chooseSourceForAnalysis => 'เลือกช่องทางรับข้อมูล';

  @override
  String get files => 'ไฟล์';

  @override
  String get gallery => 'คลังภาพ';

  @override
  String get textAudio => 'ข้อความ/เสียง';

  @override
  String get homeFabTourTitle => 'จดรายรับหรือรายจ่าย';

  @override
  String get homeFabTourDescription => 'แตะตรงนี้เพื่อจดรายรับ-รายจ่ายผ่าน AI ได้ตลอดเวลา';

  @override
  String get holdLongerToRecord => 'กดค้างไว้เพื่ออัดเสียง';

  @override
  String get recordingFailed => 'อัดเสียงไม่สำเร็จ';

  @override
  String get recordingFileMissing => 'ไม่พบไฟล์เสียง';

  @override
  String get recordingIsEmpty => 'ไม่มีเสียงในไฟล์';

  @override
  String get updateRequiredTitle => 'ต้องอัปเดตแอป';

  @override
  String get updateRequiredMessage => 'Moneko มีเวอร์ชันใหม่แล้ว โปรดอัปเดตเพื่อใช้งานแอปต่อ';

  @override
  String get configureWidgetTitle => 'ตั้งค่าวิดเจ็ต';

  @override
  String get widgetHouseholdLabel => 'สเปซ';

  @override
  String get personalScope => 'ส่วนตัว';

  @override
  String get currencyLabel => 'สกุลเงิน';

  @override
  String get noAnalysisAvailable => 'วิเคราะห์ข้อมูลไม่ได้';

  @override
  String get scenarioSaved => 'เซฟสถานการณ์แล้ว';

  @override
  String get unableToDeleteScenario => 'ลบไม่ได้';

  @override
  String get scenarioDeleted => 'ลบแล้ว';

  @override
  String get deleteScenarioConfirmation => 'แน่ใจนะว่าจะลบ? ลบแล้วกู้คืนไม่ได้นะ';

  @override
  String get startWithLastMonthsBudget => 'เริ่มจากงบเดือนก่อนเลยไหม?';

  @override
  String youHadBudgetLastMonth(Object amount) {
    return 'เดือนที่แล้วคุณตั้งไว้ $amount';
  }

  @override
  String copyBudgetWithAmount(Object amount) {
    return 'ก๊อปปี้งบ ($amount)';
  }

  @override
  String get notificationsRefreshedSuccessfully => 'รีเฟรชการแจ้งเตือนสำเร็จ';

  @override
  String get timezone => 'โซนเวลา (Timezone)';

  @override
  String get defaultsToYourDeviceTime => 'อิงตามเวลาเครื่องของคุณ';

  @override
  String get usedForDatesAndReminders => 'ไว้ใช้อ้างอิงวันที่และเวลาเตือน';

  @override
  String get chooseTimezone => 'เลือกโซนเวลา';

  @override
  String get deviceLabel => 'เครื่อง';

  @override
  String get updatingAvatar => 'กำลังอัปเดตอวตาร...';

  @override
  String failedToProcessImage(Object error) {
    return 'จัดการรูปภาพไม่สำเร็จ: $error';
  }

  @override
  String get pleaseEnterAValidName => 'โปรดใส่ชื่อที่ถูกต้อง';

  @override
  String get profileUpdated => 'อัปเดตโปรไฟล์แล้ว';

  @override
  String failedToUpdate(Object error) {
    return 'อัปเดตไม่สำเร็จ: $error';
  }

  @override
  String get signingOut => 'กำลังออกจากระบบ...';

  @override
  String get resetPasswordDiscordMessage => 'ถ้าจะเปลี่ยนรหัสผ่าน ทักทีมซัพพอร์ตใน Discord ได้เลย';

  @override
  String get openDiscord => 'เปิด Discord';

  @override
  String get authSessionCouldNotBeEstablished => 'ยืนยันตัวตนไม่สำเร็จ';

  @override
  String get unexpectedAuthError => 'เกิดข้อผิดพลาดตอนยืนยันตัวตน';

  @override
  String get completingAuthentication => 'กำลังยืนยันตัวตน...';

  @override
  String get walletSignInStatement => 'ฉันยอมรับข้อตกลงที่ https://moneko.io/terms';

  @override
  String get pocketsBudgetTourTitle => 'ตั้งงบรายเดือนของคุณ';

  @override
  String get pocketsBudgetTourDescription => 'แตะตรงนี้เพื่อแก้งบ หรือลากแถบเพื่อปรับยอด';

  @override
  String switchingToIndex(Object index) {
    return 'กำลังเปลี่ยนไปที่ $index';
  }

  @override
  String get errorInitializingRepository => 'โหลดข้อมูลเริ่มต้นไม่สำเร็จ';

  @override
  String get errorLoadingDashboard => 'โหลดหน้าแดชบอร์ดไม่สำเร็จ';

  @override
  String get selectHouseholdToManageSharedBudgets => 'เลือกสเปซเพื่อจัดการงบกองกลาง';

  @override
  String get usd => 'USD';

  @override
  String iEarnedAmountOnCategory(Object amount, Object category) {
    return 'ฉันมีรายได้ $amount จาก $category';
  }

  @override
  String get failedToUpdateExpense => 'อัปเดตรายจ่ายไม่สำเร็จ';

  @override
  String get confirm => 'ยืนยัน';

  @override
  String get thisFieldIsRequired => 'ห้ามเว้นว่าง';

  @override
  String get pleaseEnterAValidValue => 'โปรดใส่ข้อมูลให้ถูกต้อง';

  @override
  String get technicalInfo => 'ข้อมูลทางเทคนิค';

  @override
  String get retryInitialization => 'ลองโหลดใหม่';

  @override
  String get skip => 'ข้าม';

  @override
  String get nudge => 'สะกิด';

  @override
  String get you => 'คุณ';

  @override
  String get change_currency_title => 'เปลี่ยนสกุลเงิน';

  @override
  String get change_currency_desc => 'แตะตรงนี้เพื่อเปลี่ยนสกุลเงิน';

  @override
  String get homeModeTourTitle => 'สลับดูข้อมูลส่วนตัวกับสเปซ';

  @override
  String get homeModeTourDescription => 'แตะตรงนี้เพื่อสลับดูข้อมูลส่วนตัวหรือกองกลาง';

  @override
  String get topCategory => 'หมวดที่จ่ายเยอะสุด';

  @override
  String get selectAll => 'เลือกทั้งหมด';

  @override
  String get deselectAll => 'ไม่เลือกทั้งหมด';

  @override
  String get unknownMember => 'ไม่ระบุสมาชิก';

  @override
  String get totalSpent => 'ยอดจ่ายรวม';

  @override
  String sharedWithMembers(Object count) {
    return 'แชร์กับสมาชิก $count คน';
  }

  @override
  String get noTransactionsForPeriod => 'ไม่มีรายการในช่วงเวลานี้';

  @override
  String get noSavedScenariosYet => 'ยังไม่มีสถานการณ์จำลองที่เซฟไว้';

  @override
  String get allCaughtUpNoPendingInvites => 'เคลียร์หมดแล้ว! ไม่มีคำเชิญค้างอยู่';

  @override
  String get pastInvitationsWillAppearHere => 'คำเชิญเก่าๆ จะอยู่ตรงนี้';

  @override
  String get inviteNewMember => 'เชิญสมาชิกใหม่';

  @override
  String get sendLinkToJoinHousehold => 'ส่งลิงก์ชวนคนเข้าสเปซ';

  @override
  String inHours(Object count, Object plural) {
    return 'ในอีก $count ชั่วโมง';
  }

  @override
  String daysAgo(Object count, Object plural) {
    return '$count วันที่แล้ว';
  }

  @override
  String get avatarUpdated => 'อัปเดตอวตารแล้ว';

  @override
  String get setCurrency => 'ตั้งสกุลเงิน';

  @override
  String get setBudget => 'ตั้งงบ';

  @override
  String get turnOnNotifications => 'เปิดการแจ้งเตือน';

  @override
  String get inviteWithLinks => 'เชิญผ่านลิงก์';

  @override
  String get skipNow => 'ข้ามไปก่อน';

  @override
  String get selectCurrencyForDailySpending => 'เลือกสกุลเงินที่ใช้บ่อยที่สุด';

  @override
  String get createSpendingLimitForCategory => 'ตั้งลิมิตรายจ่ายแล้วรอดูเงินเก็บงอกเงย!';

  @override
  String get getNotifiedBeforeSpendingLimit => 'รับแจ้งเตือนก่อนเงินทะลุลิมิต';

  @override
  String get newMessage => 'ข้อความใหม่';

  @override
  String get closeToSpendingLimit => 'ใกล้ทะลุลิมิตแล้วนะ ระวังหน่อย!';

  @override
  String get inviteOthersToShareBudget => 'ชวนคนมาแชร์งบและจัดการเงินด้วยกันสิ';

  @override
  String get clearAppIconBadgeTitle => 'ลบเลขแจ้งเตือนบนไอคอน';

  @override
  String get clearAppIconBadgeSubtitle => 'เคลียร์เลขสีแดงบนไอคอนแอปถ้าระบบค้าง';

  @override
  String get appIconBadgeCleared => 'เคลียร์เลขบนไอคอนแล้ว';

  @override
  String get appIconBadgeNotSupported => 'เครื่องนี้ไม่รองรับเลขแจ้งเตือนบนไอคอน';

  @override
  String get appIconBadgeClearFailed => 'เคลียร์เลขบนไอคอนไม่สำเร็จ';

  @override
  String get timezoneUpdated => 'อัปเดตโซนเวลาแล้ว';

  @override
  String timezoneUpdateFailed(Object error) {
    return 'อัปเดตโซนเวลาไม่สำเร็จ: $error';
  }

  @override
  String get fixNotificationIssuesTitle => 'แก้ปัญหาไม่แจ้งเตือน';

  @override
  String get fixNotificationIssuesSubtitle => 'รีเฟรชเครื่องนี้ใหม่ถ้าแจ้งเตือนไม่เด้ง';

  @override
  String get changeAvatar => 'เปลี่ยนอวตาร';

  @override
  String get exportAsExcel => 'โหลดเป็นไฟล์ Excel';

  @override
  String get moreOptions => 'ตัวเลือกเพิ่มเติม';

  @override
  String get exportTransactions => 'โหลดไฟล์รายการ';

  @override
  String get recurringTourFabTitle => 'เพิ่มบิลประจำ';

  @override
  String get recurringTourFabDescription => 'สร้างรายรับรายจ่ายที่เกิดทุกเดือน เช่น ค่าสมาชิก บิล หรือเงินเดือน';

  @override
  String get recurringTourTabsTitle => 'ดูบิลประจำแต่ละประเภท';

  @override
  String get recurringTourTabsDescription => 'สลับแท็บเพื่อดูรายรับหรือรายจ่ายที่เกิดซ้ำ';

  @override
  String get insightsTourExampleRentGroceries => 'จ่ายค่าเช่าและซื้อของเข้าห้อง';

  @override
  String get insightsTourExampleEmergencyFund => 'เก็บเงิน 15,000 เป็นกองทุนฉุกเฉิน';

  @override
  String get insightsTourIntro => 'ถาม AI ดูสิว่าอนาคตจะเปย์ไหวไหม';

  @override
  String get insightsTourDataLine => 'คำนวณจากค่าเฉลี่ยที่ผ่านมา (อัปเดตให้อัตโนมัติ)';

  @override
  String get syncBankSectionTitle => 'ผูกบัญชีธนาคาร';

  @override
  String get syncBankAccountsTitle => 'ผูกบัญชีธนาคาร';

  @override
  String get syncBankAccountsSubtitle => 'ผูกธนาคารอย่างปลอดภัยเพื่อดึงยอดและรายการแบบอัตโนมัติ';

  @override
  String get syncBankAccountsTooltip => 'ดูวิธีผูกบัญชีผ่าน Plaid';

  @override
  String get syncBankAccountsComingSoon => 'ขณะนี้การเชื่อมต่อบัญชีธนาคารยังไม่พร้อมใช้งานในภูมิภาคของคุณ';

  @override
  String get integrations => 'ผูกแอปอื่น';

  @override
  String get account => 'บัญชี';

  @override
  String get preferences => 'ตั้งค่าทั่วไป';

  @override
  String get tapToSet => 'แตะเพื่อตั้งค่า';

  @override
  String get comingSoon => 'เร็วๆ นี้';

  @override
  String get space => 'สเปซ';

  @override
  String get privateSpace => 'สเปซส่วนตัว';

  @override
  String get sharedSpace => 'สเปซกองกลาง';

  @override
  String get sharedSpacesDescription => 'สเปซกองกลางช่วยให้คุณจัดการงบและแชร์ค่าใช้จ่ายร่วมกับคนอื่นได้';

  @override
  String get privateSpacesDescription => 'สเปซส่วนตัวมีแต่คุณที่เห็น ปลอดภัยสุดๆ เอาไว้จัดการเงินเงียบๆ คนเดียว';

  @override
  String get howDoSpacesWork => 'สเปซคืออะไร?';

  @override
  String get createSpace => 'สร้างสเปซ';

  @override
  String get inviteMembers => 'เชิญสมาชิก';

  @override
  String get onlyYou => 'เฉพาะคุณ';

  @override
  String get ownerPrivate => 'เจ้าของ (ส่วนตัว)';

  @override
  String get inviteLink => 'ลิงก์คำเชิญ';

  @override
  String get generatedInNextStep => 'จะได้ลิงก์ในขั้นตอนถัดไป';

  @override
  String get createPrivateSpace => 'สร้างสเปซส่วนตัว';

  @override
  String get pleaseEnterValidSpaceName => 'โปรดใส่ชื่อสเปซ';

  @override
  String get chooseYourSpace => 'เลือกสเปซ';

  @override
  String get spacesHelpOrganize => 'สเปซช่วยแยกกระเป๋าเงินของคุณให้เป็นสัดส่วน ลองดูสิ:';

  @override
  String get yourPersonalVault => 'เซฟส่วนตัว';

  @override
  String get privateSpaceDescription => 'พื้นที่ส่วนตัวสุดๆ ไว้จดรายจ่ายและเป้าหมายเก็บเงินที่คุณเห็นคนเดียว';

  @override
  String get betterTogether => 'จัดการด้วยกันมันกว่า';

  @override
  String get sharedSpaceDescription2 => 'ชวนแฟนหรือครอบครัวมาตั้งงบกองกลาง หารบิลรัวๆ แล้วพุ่งชนเป้าหมายไปด้วยกัน';

  @override
  String get pleaseEnterValidEmailAddress => 'โปรดใส่อีเมลให้ถูกต้อง';

  @override
  String get linkCopiedToClipboard => 'คัดลอกลิงก์แล้ว';

  @override
  String get invitationReady => 'ลิงก์เชิญพร้อมแล้ว';

  @override
  String get whoDoYouWantToInvite => 'อยากชวนใครเข้าสเปซ?';

  @override
  String get emailInviteDescription => 'ใส่อีเมลเพื่อนส่งคำเชิญตรงๆ หรือสร้างลิงก์ไปส่งเองก็ได้';

  @override
  String get emailAddressOptional => 'อีเมล (ไม่บังคับ)';

  @override
  String get emailPlaceholder => 'name@example.com';

  @override
  String get linkExpiration => 'วันหมดอายุลิงก์';

  @override
  String get createInviteLink => 'สร้างลิงก์คำเชิญ';

  @override
  String get inviteSent => 'ส่งคำเชิญแล้ว!';

  @override
  String get linkReady => 'ลิงก์พร้อมใช้งาน!';

  @override
  String get invitationEmailSent => 'ส่งอีเมลชวนแล้วนะ หรือจะเอาลิงก์ด้านล่างไปส่งเองก็ได้';

  @override
  String get shareLinkDescription => 'ส่งลิงก์นี้ให้คนที่คุณอยากชวนเข้าสเปซเลย';

  @override
  String get invalidInvitationMissingHousehold => 'ลิงก์เชิญพัง: หาข้อมูลสเปซไม่เจอ';

  @override
  String get failedToDeleteHousehold => 'ลบสเปซไม่สำเร็จ';

  @override
  String get failedToLoadHouseholdCoverImages => 'โหลดรูปหน้าปกสเปซไม่สำเร็จ';

  @override
  String get householdNamePlaceholder => 'เช่น บ้านของเรา';

  @override
  String get created => 'สร้างเมื่อ';

  @override
  String get householdCoverImage => 'รูปหน้าปกสเปซ';

  @override
  String get editHouseholdCoverImage => 'เปลี่ยนรูปหน้าปกสเปซ';

  @override
  String get tryJoiningHouseholdAgain => 'ลองเข้าสเปซใหม่อีกครั้ง';

  @override
  String get joinHouseholdPage => 'เข้าร่วมสเปซ';

  @override
  String get joinHouseholdWithInvitationLink => 'เข้าสเปซด้วยลิงก์คำเชิญ';

  @override
  String get pasteInvitationLinkFromHouseholdMember => 'แปะลิงก์ที่เพื่อนส่งมาเลย';

  @override
  String get benefitsOfJoiningHousehold => 'ข้อดี: ดูงบกองกลาง เช็คสถานะการเงิน และตัดสินใจเรื่องเงินไปพร้อมกันได้';

  @override
  String get joiningHouseholdPleaseWait => 'กำลังเข้าสเปซ รอแป๊บนึงนะ...';

  @override
  String get successfullyJoinedHousehold => 'เข้าสเปซสำเร็จแล้ว';

  @override
  String get goToHouseholdOverview => 'ไปที่หน้าสเปซเลย';

  @override
  String get loadingGroupMembers => 'กำลังโหลดสมาชิก...';

  @override
  String get splitGroupNotFound => 'ไม่พบกลุ่มหารบิล';

  @override
  String get coverImageSemanticLabel => 'รูปหน้าปก';

  @override
  String get managePrivateSpace => 'จัดการสเปซส่วนตัว';

  @override
  String get manageSharedSpace => 'จัดการสเปซกองกลาง';

  @override
  String get onboardingFinishNextUp => 'ขั้นตอนต่อไป';

  @override
  String get onboardingFinishHighlightCaptureTitle => 'จดรายจ่ายอัจฉริยะ';

  @override
  String get onboardingFinishHighlightCaptureBody => 'พิมพ์คุย ถ่ายใบเสร็จ หรืออัดเสียง ก็จดได้หมด';

  @override
  String get onboardingFinishHighlightPocketsTitle => 'แบ่งเงินใส่พ็อกเก็ต';

  @override
  String get onboardingFinishHighlightPocketsBody => 'แบ่งงบรายเดือนเป็นซองๆ แล้วคอยเช็คว่าเหลือใช้เท่าไหร่';

  @override
  String get onboardingFinishHighlightHouseholdTitle => 'แชร์กับครอบครัว';

  @override
  String get onboardingFinishHighlightHouseholdBody => 'จัดการเงินคนเดียวชิลๆ หรือแชร์งบกับคนในบ้านก็ได้';

  @override
  String get onboardingFinishHighlightInsightsTitle => 'รู้ลึกเรื่องการใช้เงิน';

  @override
  String get onboardingFinishHighlightInsightsBody => 'ลองถาม AI สิว่า \"เดือนหน้าจะซื้อไอแพดไหวไหม?\"';

  @override
  String get claimFreeTrial => 'ทดลองใช้ฟรีเลย';

  @override
  String get youreAllSet => 'พร้อมใช้งานแล้ว!';

  @override
  String get claimYourFreeTrialToUnlockAllFeatures => 'รับสิทธิ์ทดลองใช้ฟรีเพื่อปลดล็อกฟีเจอร์ทุกอัน';

  @override
  String get startYourJourneyWithMoneko => 'เริ่มต้นใช้งาน Moneko';

  @override
  String get oneMonthFreePremiumAccess => 'ใช้พรีเมียมฟรีเต็มๆ 1 เดือน';

  @override
  String get premiumFeatures => 'ฟีเจอร์พรีเมียม';

  @override
  String get syncAcrossDevices => 'ใช้งานได้หลายเครื่อง ข้อมูลตรงกัน';

  @override
  String get sharedSpacesAndBudgets => 'แชร์สเปซและงบกับคนอื่นได้';

  @override
  String joinDiscordForMonthVoucher(int months) {
    return 'เข้า Discord รับโค้ดพรีเมียมฟรี $months เดือน';
  }

  @override
  String joinOurDiscordForVoucher(int months) {
    return 'เข้าร่วม Discord ของเราเพื่อรับสิทธิ์ใช้งานพรีเมียมฟรี $months เดือน!';
  }

  @override
  String get yourSubscriptionHasExpired => 'สมาชิกพรีเมียมของคุณหมดอายุแล้ว';

  @override
  String get resubscribeToContinueEnjoying => 'ต่ออายุเพื่อใช้งานฟีเจอร์พรีเมียมและข้อมูลเชิงลึกได้อย่างต่อเนื่อง';

  @override
  String get continuePremiumAccess => 'ใช้งานพรีเมียมต่อ';

  @override
  String get allPremiumFeatures => 'ฟีเจอร์พรีเมียมทั้งหมด';

  @override
  String get resubscribe => 'สมัครสมาชิกใหม่';

  @override
  String get dangerZone => 'โซนอันตราย';

  @override
  String get deleteHousehold => 'ลบสเปซ';

  @override
  String get saved => 'บันทึกเรียบร้อย';

  @override
  String get allGroupMembers => 'สมาชิกทุกคนในกลุ่ม';

  @override
  String get justMyself => 'เฉพาะฉันเท่านั้น';

  @override
  String get privateSpaceDescriptionFooter => 'มีเพียงคุณเท่านั้นที่มองเห็นสเปซนี้';

  @override
  String get sharedSpaceDescriptionFooter => 'สมาชิกทุกคนสามารถดูยอดเงินและรายการธุรกรรมได้';

  @override
  String get spaceVisibility => 'การมองเห็นสเปซ';

  @override
  String get whoCanSeeAndAddExpense => 'ใครดูและเพิ่มรายจ่ายได้บ้าง?';

  @override
  String get everyoneInSpaceCanViewAndAddTransactions => 'ทุกคนในสเปซสามารถดูและเพิ่มรายการได้ คุณสามารถชวนสมาชิกเพิ่มได้ในขั้นตอนถัดไป';

  @override
  String get onlyYouCanSeeAndAddTransactionsInThisSpace => 'มีเพียงคุณเท่านั้นที่สามารถดูและเพิ่มรายการในสเปซนี้ได้';

  @override
  String get nameThisSpace => 'ตั้งชื่อสเปซ';

  @override
  String get spaceDeletedSuccessfully => 'ลบสเปซเรียบร้อยแล้ว';

  @override
  String get failedToDelete => 'ลบไม่สำเร็จ';

  @override
  String get continueButton => 'ดำเนินการต่อ';

  @override
  String get createFromTemplate => 'สร้างจากเทมเพลต';

  @override
  String get createFromTemplateDesc => 'เลือกเทมเพลตเพื่อตั้งงบประมาณอย่างรวดเร็ว';

  @override
  String get templateRentHeavyTitle => 'เน้นค่าเช่าและของใช้จำเป็น';

  @override
  String get templateRentHeavyDesc => 'เน้นการจัดการที่พักอาศัยและของใช้พื้นฐาน';

  @override
  String get templateBalancedTitle => 'สายสมดุลเบื้องต้น';

  @override
  String get templateBalancedDesc => 'แบ่งตามสูตร 50/30/20 (จำเป็น/ความสุข/เงินออม)';

  @override
  String get template_couple_dink_title => 'คู่รักวัยทำงาน (DINKs)';

  @override
  String get template_couple_dink_desc => 'คู่รักที่ทำงานทั้งคู่และยังไม่มีลูก เน้นการแบ่งเงินแบบ 50/30/20';

  @override
  String get template_couple_fire_title => 'สายเก็บเงินโหด (FIRE)';

  @override
  String get template_couple_fire_desc => 'เน้นอัตราการออมที่สูงเป็นพิเศษ เพื่อเกษียณเร็วหรือเป้าหมายใหญ่';

  @override
  String get template_couple_debt_title => 'สายปลดหนี้';

  @override
  String get template_couple_debt_desc => 'เน้นการโปะหนี้ให้หมดก่อนเริ่มใช้จ่ายฟุ่มเฟือย';

  @override
  String get template_couple_foodies_title => 'สายกินตัวจริง';

  @override
  String get template_couple_foodies_desc => 'สำหรับคู่รักที่รักการทานข้าวนอกบ้านและซื้อวัตถุดิบพรีเมียม';

  @override
  String get template_couple_home_title => 'คนเพิ่งมีบ้าน';

  @override
  String get template_couple_home_desc => 'เน้นงบไปที่ค่าผ่อนบ้าน การรีโนเวท และของตกแต่ง';

  @override
  String get template_couple_travel_title => 'สายเที่ยวและผจญภัย';

  @override
  String get template_couple_travel_desc => 'สำหรับทริปใหญ่ หรือคนที่รักการเดินทางเป็นชีวิตจิตใจ';

  @override
  String get template_family_bal_title => 'ครอบครัวมาตรฐาน';

  @override
  String get template_family_bal_desc => 'งบประมาณพื้นฐานสำหรับครอบครัวที่มีลูก';

  @override
  String get template_family_single_title => 'ครอบครัวรายได้ทางเดียว';

  @override
  String get template_family_single_desc => 'เน้นการคุมงบอย่างรัดกุมสำหรับครอบครัวที่ทำงานคนเดียว';

  @override
  String get template_family_pets_title => 'ทาสสัตว์เลี้ยง';

  @override
  String get template_family_pets_desc => 'สำหรับบ้านที่เลี้ยงสัตว์และมีค่าใช้จ่ายจุกจิกตามมา';

  @override
  String get template_family_health_title => 'สายรักษาสุขภาพ';

  @override
  String get template_family_health_desc => 'เน้นงบไปที่ค่ารักษาพยาบาล การดูแลสุขภาพ และบำบัด';

  @override
  String get template_family_active_title => 'สายกิจกรรม';

  @override
  String get template_family_active_desc => 'เน้นค่าเรียนพิเศษ กีฬา ดนตรี และชมรมต่างๆ';

  @override
  String get template_family_host_title => 'สายปาร์ตี้/จัดงาน';

  @override
  String get template_family_host_desc => 'สำหรับคนที่ชอบจัดงานสังสรรค์ มีแขกมาบ้าน หรือออกงานสังคมบ่อย';

  @override
  String get template_mates_split_title => 'แชร์ค่าใช้จ่ายในบ้าน';

  @override
  String get template_mates_split_desc => 'แชร์เฉพาะบิลส่วนกลาง ส่วนของใช้ส่วนตัวแยกกระเป๋ากัน';

  @override
  String get template_mates_party_title => 'เพื่อนสายตี้';

  @override
  String get template_mates_party_desc => 'งบส่วนกลางสำหรับงานปาร์ตี้ เครื่องดื่ม และการสังสรรค์';

  @override
  String get template_mates_nomads_title => 'ชาว Digital Nomads';

  @override
  String get template_mates_nomads_desc => 'กลุ่มคนทำงานทางไกลที่แชร์ที่พักหรือ Co-working space ร่วมกัน';

  @override
  String get template_mates_student_title => 'เด็กหอ';

  @override
  String get template_mates_student_desc => 'เน้นความประหยัดขั้นสุด สำหรับค่าอาหารและอุปกรณ์การเรียน';

  @override
  String get template_mates_communal_title => 'อยู่แบบคอมมูน';

  @override
  String get template_mates_communal_desc => 'สไตล์สโลว์ไลฟ์ แชร์ค่าอาหารและของใช้ในบ้านร่วมกันทุกอย่าง';

  @override
  String get template_mates_min_title => 'มินิมอลสายแชร์';

  @override
  String get template_mates_min_desc => 'แชร์แค่ค่าเช่าและค่าน้ำไฟ ที่เหลือจัดการเองส่วนตัว';

  @override
  String get template_pers_freelancer_title => 'ฟรีแลนซ์';

  @override
  String get template_pers_freelancer_desc => 'จัดการรายได้ที่ไม่แน่นอน พร้อมสำรองเงินไว้จ่ายภาษี';

  @override
  String get template_pers_student_title => 'นักศึกษามหาวิทยาลัย';

  @override
  String get template_pers_student_desc => 'บริหารค่าเรียนที่ค่อนข้างสูง พร้อมการใช้ชีวิตแบบประหยัด';

  @override
  String get template_pers_luxury_title => 'รายได้สูง ไลฟ์สไตล์หรู';

  @override
  String get template_pers_luxury_desc => 'เน้นการใช้จ่ายเพื่อความสุข การกินเที่ยว และการดูแลตัวเองระดับพรีเมียม';

  @override
  String get template_pers_car_title => 'สายเดินทาง/คนรักรถ';

  @override
  String get template_pers_car_desc => 'เน้นงบค่าน้ำมัน การซ่อมบำรุง และค่าแต่งรถ';

  @override
  String get template_pers_bio_title => 'สายฟิตเนส/ไบโอแฮคเกอร์';

  @override
  String get template_pers_bio_desc => 'เน้นงบอาหารเสริม ยิม และอาหารออร์แกนิก';

  @override
  String get template_pers_gamer_title => 'สายเทคและเกมเมอร์';

  @override
  String get template_pers_gamer_desc => 'เน้นอุปกรณ์ไอที เกม และบริการดิจิทัลต่างๆ';

  @override
  String get categoryHealthInsurance => 'ประกันสุขภาพ';

  @override
  String get categoryHomeInsurance => 'ประกันที่พักอาศัย';

  @override
  String get categoryLifeInsurance => 'ประกันชีวิต';

  @override
  String get categoryRentersInsurance => 'ประกันผู้เช่า';

  @override
  String get exportExcel => 'ส่งออก Excel';

  @override
  String get exportReceiptsZip => 'ส่งออกไฟล์ ZIP ใบเสร็จ';

  @override
  String get noReceiptsFound => 'ไม่พบใบเสร็จ';

  @override
  String get multipleCurrencies => 'หลายสกุลเงิน';

  @override
  String get importData => 'นำเข้าข้อมูล';

  @override
  String get importStepSelect => 'เลือกไฟล์';

  @override
  String get importStepMap => 'จับคู่ข้อมูล';

  @override
  String get importStepPreview => 'ตรวจสอบ';

  @override
  String get importSelectFileHint => 'เลือกไฟล์ที่จะนำเข้า';

  @override
  String importColumnNumber(int number) {
    return 'คอลัมน์ที่ $number';
  }

  @override
  String get noFileSelected => 'ยังไม่ได้เลือกไฟล์';

  @override
  String get csvTxtSupported => 'รองรับไฟล์ CSV, TSV, TXT, PDF, XLSX และ XLS';

  @override
  String get importNoTable => 'ยังไม่มีข้อมูลที่จะแสดง';

  @override
  String get selectColumn => 'เลือกคอลัมน์';

  @override
  String get importMapHint => 'จับคู่คอลัมน์ของคุณให้ตรงกับระบบของ Moneko';

  @override
  String get back => 'ย้อนกลับ';

  @override
  String get type => 'ประเภท';

  @override
  String get importPreviewHint => 'ตรวจสอบความถูกต้องก่อนนำเข้าข้อมูลจริง';

  @override
  String get skipDuplicates => 'ข้ามรายการซ้ำ';

  @override
  String get importRowError => 'ต้องแก้ไข';

  @override
  String get importRowDuplicate => 'รายการซ้ำ';

  @override
  String get importRowReady => 'พร้อม';

  @override
  String get importRow => 'แถวข้อมูล';

  @override
  String get importErrorInvalidDate => 'รูปแบบวันที่ไม่ถูกต้อง';

  @override
  String get importErrorInvalidAmount => 'จำนวนเงินไม่ถูกต้อง';

  @override
  String get importErrorUnknown => 'ข้อมูลไม่ครบถ้วน';

  @override
  String get importEditRowTitle => 'แก้ไขข้อมูล';

  @override
  String get importEditDateHint => 'เลือกวันที่';

  @override
  String get importEditAmountHint => 'เช่น 24.99';

  @override
  String get importEditCategoryHint => 'เช่น ของใช้ในบ้าน';

  @override
  String get importEditDescriptionHint => 'บันทึกย่อ (ระบุหรือไม่ก็ได้)';

  @override
  String get importEditSave => 'บันทึก';

  @override
  String get importEditInvalidTitle => 'โปรดแก้ไขข้อมูลเหล่านี้';

  @override
  String get importing => 'กำลังนำเข้า…';

  @override
  String get importConfirm => 'ยืนยันการนำเข้า';

  @override
  String get imported => 'นำเข้าสำเร็จแล้ว';

  @override
  String get failed => 'ไม่สำเร็จ';

  @override
  String get rows => 'แถว';

  @override
  String get valid => 'ถูกต้อง';

  @override
  String get errors => 'ข้อผิดพลาด';

  @override
  String get duplicates => 'รายการซ้ำ';

  @override
  String get importSelectFileTitle => 'เลือกไฟล์';

  @override
  String get file => 'ไฟล์';

  @override
  String get importMapTitle => 'จับคู่คอลัมน์';

  @override
  String get summary => 'สรุปผล';

  @override
  String get options => 'ตัวเลือก';

  @override
  String get required => 'จำเป็น';

  @override
  String get optional => 'ระบุหรือไม่ก็ได้';

  @override
  String get accountOverview => 'ภาพรวมบัญชี';

  @override
  String get displayCurrency => 'สกุลเงินที่แสดง';

  @override
  String get displayCurrencyTooltip => 'ยอดเงินทั้งหมดในหน้านี้ถูกแปลงเป็นสกุลเงินหลักของคุณโดยประมาณ';

  @override
  String get activeAccounts => 'บัญชีที่ใช้งานอยู่';

  @override
  String get financialOverview => 'ภาพรวมการเงิน';

  @override
  String get incomeThisMonth => 'รายรับเดือนนี้';

  @override
  String get expensesThisMonth => 'รายจ่ายเดือนนี้';

  @override
  String get netFlow => 'กระแสเงินสุทธิ';

  @override
  String get netFlowBreakdown => 'รายละเอียดกระแสเงิน';

  @override
  String get totalExpense => 'รายจ่ายรวม';

  @override
  String get netResult => 'ยอดสุทธิ';

  @override
  String get dailyAverage => 'เฉลี่ยรายวัน';

  @override
  String get averageDailySpend => 'ค่าใช้จ่ายเฉลี่ยต่อวัน';

  @override
  String get daysTracked => 'วันที่บันทึก';

  @override
  String get statistics => 'สถิติ';

  @override
  String get trend => 'แนวโน้ม';

  @override
  String get chart => 'กราฟ';

  @override
  String get spendingTrend => 'แนวโน้มการใช้จ่าย';

  @override
  String get topInsight => 'ข้อมูลสำคัญ';

  @override
  String get percentOfSpend => '% ของรายจ่าย';

  @override
  String get insight => 'ข้อมูลเชิงลึก';

  @override
  String get accountsAnalysis => 'วิเคราะห์บัญชี';

  @override
  String get spendByAccount => 'รายจ่ายตามบัญชี';

  @override
  String get accountSpend => 'ยอดจ่ายผ่านบัญชี';

  @override
  String get noAccountActivity => 'ยังไม่มีความเคลื่อนไหวในบัญชี';

  @override
  String get viewAllTransactions => 'ดูรายการทั้งหมด';

  @override
  String get topCategories => 'หมวดหมู่ยอดนิยม';

  @override
  String get transactionsUpper => 'รายการธุรกรรม';

  @override
  String get charts => 'กราฟ';

  @override
  String get accountsList => 'รายชื่อบัญชี';

  @override
  String get transactionsInCategory => 'รายการในหมวดหมู่';

  @override
  String get totalAccounts => 'บัญชีทั้งหมด';

  @override
  String get currencies => 'สกุลเงิน';

  @override
  String get totalTransactions => 'รายการทั้งหมด';

  @override
  String get personal => 'ส่วนตัว';

  @override
  String get ofWord => 'จาก';

  @override
  String get accountSpent => 'จ่ายไป';

  @override
  String get accountIncome => 'ได้รับ';

  @override
  String get accountSpendLabel => 'ยอดจ่าย';

  @override
  String get noExpensesRecorded => 'ยังไม่มีการบันทึกรายจ่ายในเดือนนี้';

  @override
  String get transactionsCount => 'รายการ';

  @override
  String get noTransactionsRecorded => 'ไม่มีรายการในเดือนนี้';

  @override
  String get noExpensesDisplay => 'ไม่มีรายจ่ายที่จะแสดง';

  @override
  String get importInto => 'นำเข้าสู่';

  @override
  String get importColumnFormat => 'รูปแบบคอลัมน์';

  @override
  String get importSplitDebitCredit => 'แยกคอลัมน์ รายรับ/รายจ่าย (Debit/Credit)';

  @override
  String get importSplitDebitCreditHint => 'เปิดใช้งานหากยอดเงินเข้าและออกอยู่คนละคอลัมน์กัน';

  @override
  String get importFieldDebit => 'คอลัมน์รายจ่าย (Debit)';

  @override
  String get importFieldCredit => 'คอลัมน์รายรับ (Credit)';

  @override
  String get importFieldBalance => 'คอลัมน์ยอดคงเหลือ';

  @override
  String get importFieldReference => 'รหัสอ้างอิง';

  @override
  String get noSplitTransactionsFound => 'ไม่พบรายการที่แชร์จ่าย';

  @override
  String get netSplitPosition => 'ยอดสรุปการแชร์จ่าย';

  @override
  String get howThisIsCalculated => 'วิธีการคำนวณ';

  @override
  String ofTotalAmount(Object totalAmount) {
    return 'จากยอดทั้งหมด $totalAmount';
  }

  @override
  String get expenseTitle => 'รายจ่าย';

  @override
  String get amountPlaceholder => 'จำนวนเงิน';

  @override
  String get noteOptional => 'บันทึกย่อ (ระบุหรือไม่ก็ได้)';

  @override
  String get memberName => 'สมาชิก';

  @override
  String get youLabel => 'คุณ';

  @override
  String get unknownLabel => '?';

  @override
  String get selectEllipsis => 'เลือก...';

  @override
  String get howItSCalculated => 'วิธีการคำนวณ';

  @override
  String get appExperience => 'ประสบการณ์การใช้งาน';

  @override
  String get restartOnboarding => 'เริ่มขั้นตอนแนะนำใหม่อีกครั้ง';

  @override
  String get tryAiLoggingTitle => 'พบกับ Moneko ผู้ช่วย AI คนใหม่ของคุณ!';

  @override
  String get tryNow => 'ลองเลย';

  @override
  String get tryAiLoggingSubtitle => 'ถ่ายรูป พิมพ์ หรือพูด—การจดรายจ่ายจะง่ายและสนุกกว่าที่เคย!';

  @override
  String get tryAiLoggingFilesHint => 'มีใบเสร็จไหม? ส่งมาให้เราได้เลย!';

  @override
  String get aiFirstLogCongratsTitle => 'ว้าว! คุณเก่งมาก!';

  @override
  String aiFirstLogCongratsBody(num count, Object target) {
    return 'ยอดเยี่ยม! Moneko เพิ่ม $count รายการลงใน $target ให้คุณแล้ว ทำต่อไปนะ!';
  }

  @override
  String get aiLogSummaryTitle => 'สิ่งที่ Moneko ตรวจพบ!';

  @override
  String aiLogSummaryMore(num count) {
    return 'และอีก $count รายการ';
  }

  @override
  String get aiLogSummaryFallback => 'รายการธุรกรรม';

  @override
  String get aiLogMetaBreakdown => 'รายการย่อย';

  @override
  String get aiPromptExamplesTitle => 'ลองพูดแบบนี้ดูสิ';

  @override
  String get aiPromptExamplesDescription => 'Moneko สามารถแยกวันที่ หมวดหมู่ ร้านค้า หรือแม้แต่แยกรายการย่อยให้คุณได้!';

  @override
  String get aiPromptExample1 => 'กินข้าวเที่ยง 150 บาท วันนี้ที่ MK';

  @override
  String get aiPromptExample2 => 'ซื้อของใช้ในบ้าน 420 บาท เมื่อวาน';

  @override
  String get aiPromptExample3 => 'จ่าย Grab 120 บาท แบ่งเป็นค่ารถกับทิป';

  @override
  String get aiCapabilitiesHint => 'เราจะระบุวันที่ หมวดหมู่ และสกุลเงินให้คุณโดยอัตโนมัติ พร้อมแยกรายการย่อยถ้ามี';

  @override
  String get pocketsIntroTitle => 'จัดระเบียบเงินของคุณ!';

  @override
  String get pocketsIntroSubtitle => 'แบ่งเงินออกเป็นซอง (พ็อกเก็ต) เช่น ของใช้ในบ้าน, กินเที่ยว เพื่อให้รู้ว่าเงินถูกใช้ไปกับอะไรบ้าง!';

  @override
  String get pocketsIntroSetBudgetFirst => 'ตั้งงบประมาณก่อน';

  @override
  String get pocketsIntroSetBudgetHint => 'คุณต้องตั้งงบประมาณรายเดือนก่อน จึงจะสามารถแบ่งเงินใส่พ็อกเก็ตได้';

  @override
  String get pocketsIntroCreatePocket => 'สร้างพ็อกเก็ตแรก';

  @override
  String get pocketsIntroUseTemplate => 'ใช้เทมเพลต';

  @override
  String get pocketsIntroBenefitTrack => 'ติดตามตามหมวดหมู่';

  @override
  String get pocketsIntroBenefitLimit => 'ควบคุมไม่ให้ใช้เกินงบ';

  @override
  String get pocketsIntroBenefitVisual => 'เห็นภาพรวมชัดเจน';

  @override
  String get pocketsIntroOrCustom => 'หรือจะสร้างพ็อกเก็ตเองตามใจชอบ';

  @override
  String get orbitBubbleExpense1 => 'กาแฟ 80 บาท';

  @override
  String get orbitBubbleExpense2 => 'ของเข้าบ้าน 450';

  @override
  String get orbitBubbleExpense3 => 'ชาไข่มุก 45';

  @override
  String get orbitBubbleInsight1 => 'ทริปญี่ปุ่นเดือนหน้าไหวไหม?';

  @override
  String get orbitBubbleInsight2 => 'เดือนนี้ยังอยู่ในงบไหม?';

  @override
  String get orbitBubbleInsight3 => 'ใช้ค่ากินไปเท่าไหร่แล้ว?';

  @override
  String get lastMonth => 'เดือนที่แล้ว';

  @override
  String get onboardingFinishHighlightSharedExpenses => 'แชร์รายจ่ายง่ายๆ ด้วย Moneko';

  @override
  String get onboardingFinishHighlightFreeTrial => 'ทดลองใช้ Moneko ฟรี 30 วัน';

  @override
  String get onboardingFinishHighlightLogExpenses => 'จดรายจ่ายด้วยเสียง ข้อความ รูป หรือแชท';

  @override
  String get onboardingFinishHighlightWhatsApp => 'เพิ่มรายจ่ายได้โดยตรงจาก WhatsApp';

  @override
  String get onboardingFinishHighlightSharedBudgets => 'แชร์งบประมาณกับแฟนหรือครอบครัว';

  @override
  String get onboardingFinishHighlightOnePlan => 'แผนเดียวใช้ได้ครอบคลุมทั้งบ้าน';

  @override
  String get onboardingFinishHighlightEnvelopeBudgeting => 'แบ่งเงินใส่ซอง (Envelope Budgeting) แบบง่ายๆ';

  @override
  String get settingsDeleteAccountTitle => 'ยืนยันการลบบัญชี?';

  @override
  String get settingsDeleteAccountDescription => 'การดำเนินการนี้จะลบบัญชีและข้อมูลทั้งหมดของคุณอย่างถาวรและไม่สามารถกู้คืนได้ โปรดพิมพ์คำว่า DELETE เพื่อยืนยัน';

  @override
  String get settingsDeleteAccountButton => 'ลบบัญชี';

  @override
  String get settingsDeleteAccountConfirmValidation => 'พิมพ์ DELETE เพื่อยืนยัน';

  @override
  String get settingsDeleteAccountInProgress => 'กำลังลบบัญชี...';

  @override
  String get settingsDeleteAccountSuccess => 'ลบบัญชีเรียบร้อยแล้ว';

  @override
  String get settingsDeleteAccountTileBusy => 'กำลังลบ...';

  @override
  String get connectTelegram => 'เชื่อมต่อ Telegram';

  @override
  String get telegramVerification => 'การยืนยันตัวตน Telegram';

  @override
  String get telegramVerified => 'ยืนยัน Telegram เรียบร้อย';

  @override
  String get yourTelegramIsSuccessfullyLinked => 'เชื่อมต่อบัญชี Telegram ของคุณสำเร็จแล้ว';

  @override
  String get verifyingYourTelegram => 'กำลังตรวจสอบบัญชี Telegram...';

  @override
  String get enterThe6DigitCodeFromTelegram => 'กรอกรหัส 6 หลักที่ได้รับจาก Telegram';

  @override
  String telegramLinkConfirmChat(Object name) {
    return 'การดำเนินการนี้จะเชื่อมต่อแชต Telegram “$name” กับบัญชี Moneko ของคุณ ผู้ที่ใช้แชตนี้จะดูและแก้ไขข้อมูลของคุณได้ ยืนยันเฉพาะเมื่อเป็นแชตของคุณเท่านั้น';
  }

  @override
  String get telegramVerifiedSuccessfully => 'ยืนยัน Telegram สำเร็จ';

  @override
  String get fasterLoggingTipTitle => 'เคล็ดลับการจดให้ไวขึ้น';

  @override
  String get fasterLoggingTipDescription => 'คุณสามารถตั้งค่าปุ่มกดค้าง (Quick Action) เพื่อจดรายจ่ายได้รวดเร็วยิ่งขึ้น';

  @override
  String get pressAndHoldQuickAction => 'ตั้งค่าคำสั่งด่วนเมื่อกดค้าง';

  @override
  String get takePhotoWithCamera => 'ถ่ายภาพด้วยกล้อง';

  @override
  String get choosePhotoFromLibrary => 'เลือกรูปจากคลังภาพ';

  @override
  String get recordWithAudio => 'บันทึกด้วยเสียง';

  @override
  String get showTextInputDrawer => 'เปิดช่องพิมพ์ข้อความ';

  @override
  String get notSet => 'ยังไม่ได้ตั้งค่า';

  @override
  String quickActionUpdated(Object action) {
    return 'อัปเดตคำสั่งด่วนแล้ว: $action';
  }

  @override
  String get microphonePermissionRequiredForQuickAudioLogging => 'โปรดอนุญาตให้เข้าถึงไมโครโฟนเพื่อใช้งานการบันทึกเสียง';

  @override
  String unableToStartRecording(Object error) {
    return 'ไม่สามารถเริ่มบันทึกเสียงได้: $error';
  }

  @override
  String get recordingTooShort => 'การบันทึกเสียงสั้นเกินไป';

  @override
  String unableToProcessRecording(Object error) {
    return 'ประมวลผลเสียงไม่สำเร็จ: $error';
  }

  @override
  String get releaseToCancel => 'ปล่อยเพื่อยกเลิก';

  @override
  String get slideRightToCancel => 'ปัดขวาเพื่อยกเลิก';

  @override
  String get telegramConnected => 'เชื่อมต่อ Telegram แล้ว';

  @override
  String get siriShortcuts => 'คำสั่งลัด Siri';

  @override
  String get siriShortcutsDescription => 'จดรายจ่ายได้โดยไม่ต้องเปิดแอป แค่พูดว่า: “Log expense with Moneko”';

  @override
  String get siriShortcutsOpenShortcuts => 'เปิดแอปคำสั่งลัด (Shortcuts)';

  @override
  String get siriShortcutsReady => 'พร้อมใช้งาน';

  @override
  String get siriShortcutsNeedsRefresh => 'ต้องรีเฟรช';

  @override
  String get siriShortcutsSetupRequired => 'ยังไม่ได้ตั้งค่า';

  @override
  String get siriShortcutsChecking => 'กำลังตรวจสอบ...';

  @override
  String get siriShortcutsSyncFailed => 'ซิงค์การตั้งค่า Siri ไม่สำเร็จ';

  @override
  String get siriShortcutsOpenFailed => 'ไม่สามารถเปิดแอปคำสั่งลัดได้';

  @override
  String get whatsAppAccessLimitedTitle => 'การเข้าถึง WhatsApp อาจถูกจำกัด';

  @override
  String whatsAppAccessLimitedDescription(Object countryName) {
    return 'การใช้งาน WhatsApp ถูกจำกัดในบางประเทศ รวมถึงใน $countryName ซึ่งอยู่นอกเหนือการควบคุมของเรา เราขอแนะนำให้ใช้ Telegram แทนเพื่อการใช้งานที่ราบรื่น หากนี่เป็นข้อผิดพลาด คุณสามารถดำเนินการต่อได้ด้านล่าง';
  }

  @override
  String get continueAnyway => 'ดำเนินการต่อ';

  @override
  String get premium => 'พรีเมียม';

  @override
  String get free => 'ฟรี';

  @override
  String get support => 'ช่วยเหลือและสนับสนุน';

  @override
  String get reportABug => 'รายงานปัญหา/บั๊ก';

  @override
  String get submitNewFeatureRequest => 'เสนอแนะฟีเจอร์ใหม่';

  @override
  String version(Object version) {
    return 'เวอร์ชัน $version';
  }

  @override
  String get couldNotLaunchTelegram => 'ไม่สามารถเปิดแอป Telegram ได้';

  @override
  String get couldNotLaunchWhatsApp => 'ไม่สามารถเปิดแอป WhatsApp ได้';

  @override
  String get attachAScreenshot => 'แนบภาพหน้าจอ';

  @override
  String get chooseFromLibrary => 'เลือกจากคลังภาพ';

  @override
  String get pleaseDescribeTheIssueBeforeSubmitting => 'โปรดอธิบายปัญหาของคุณก่อนส่ง';

  @override
  String supportMessageTooShort(int count) {
    return 'ช่วยเล่าเพิ่มอีกนิด อย่างน้อย $count ตัวอักษร';
  }

  @override
  String get ticketSubmittedWeWillFollowUpSoon => 'ส่งข้อมูลเรียบร้อยแล้ว เราจะรีบดำเนินการให้เร็วที่สุด';

  @override
  String get somethingWentWrongWhileSubmittingTicket => 'เกิดข้อผิดพลาดในการส่งข้อมูล โปรดลองอีกครั้ง';

  @override
  String get submit => 'ส่ง';

  @override
  String get attachScreenshots => 'แนบภาพหน้าจอ';

  @override
  String get addAnotherAttachment => 'เพิ่มไฟล์แนบ';

  @override
  String addUpToImagesUnder5MBEach(Object max) {
    return 'แนบรูปได้สูงสุด $max รูป (ขนาดไม่เกิน 5 MB ต่อรูป)';
  }

  @override
  String ofAttached(Object count, Object max) {
    return 'แนบแล้ว $count จาก $max รูป';
  }

  @override
  String get deviceInformation => 'ข้อมูลอุปกรณ์';

  @override
  String get includeAnonymizedDiagnostics => 'รวมข้อมูลการวิเคราะห์ (แบบไม่ระบุตัวตน) เพื่อช่วยในการแก้ปัญหา';

  @override
  String get tellUsWhatWentWrong => 'เกิดปัญหาอะไรขึ้น? บอกเราหน่อยเพื่อให้เราช่วยแก้ไข (แนบรูปภาพจะดีมาก)';

  @override
  String get shareIdeasFeatureRequests => 'แชร์ไอเดีย ขอฟีเจอร์ใหม่ หรือบอกความรู้สึกของคุณที่มีต่อ Moneko';

  @override
  String get whatHappenedIncludeSteps => 'เกิดอะไรขึ้น? รบกวนแจ้งขั้นตอนก่อนเกิดปัญหา (ถ้าจำได้)';

  @override
  String get shareYourThoughtsFeatureIdeas => 'แชร์ความคิดเห็น ไอเดีย หรือฟีเจอร์ที่คุณอยากเห็น';

  @override
  String get thanksBugReportQueue => 'ขอบคุณ! เราได้รับรายงานบั๊กของคุณแล้ว และจะแจ้งความคืบหน้าทางอีเมล';

  @override
  String get thanksFeedbackTicketLogged => 'ขอบคุณสำหรับข้อเสนอแนะ! เราบันทึกข้อมูลแล้ว และจะติดต่อกลับหากต้องการข้อมูลเพิ่ม';

  @override
  String get eachScreenshotMustBeSmallerThan5MB => 'ภาพหน้าจอแต่ละรูปต้องมีขนาดไม่เกิน 5 MB';

  @override
  String get currentTimezone => 'เขตเวลาปัจจุบัน';

  @override
  String get deviceTimezone => 'เขตเวลาของอุปกรณ์';

  @override
  String get yourCountry => 'ประเทศของคุณ';

  @override
  String get reportABugTitle => 'รายงานบั๊ก';

  @override
  String get submitNewFeatureRequestTitle => 'ขอฟีเจอร์ใหม่';

  @override
  String get tellUsWhatWentWrongDescription => 'แจ้งปัญหาที่พบเพื่อให้เราเร่งแก้ไข (แนบรูปภาพประกอบจะช่วยได้มาก)';

  @override
  String get shareIdeasFeatureRequestsDescription => 'แชร์ไอเดีย หรือฟีเจอร์ใหม่ๆ ที่คุณอยากให้มีในแอป';

  @override
  String get whatHappenedIncludeStepsPlaceholder => 'อธิบายสิ่งที่เกิดขึ้น หรือขั้นตอนก่อนเกิดปัญหา';

  @override
  String get shareYourThoughtsFeatureIdeasPlaceholder => 'แชร์ความต้องการหรือไอเดียเจ๋งๆ ของคุณที่นี่';

  @override
  String get missingCategoryHint => 'หาหมวดหมู่ไม่เจอใช่ไหม? เพิ่มเองได้เลยที่ ';

  @override
  String get categories => 'หมวดหมู่';

  @override
  String get noResultsFound => 'ไม่พบผลลัพธ์';

  @override
  String get edit => 'แก้ไข';

  @override
  String get previewMockReceiptNoted => 'โหมดพรีวิว: บันทึกใบเสร็จจำลองแล้ว (ข้อมูลจะไม่ถูกบันทึกจริง)';

  @override
  String get previewMockUpdatesApplied => 'โหมดพรีวิว: อัปเดตข้อมูลจำลองแล้ว (ข้อมูลจะไม่ถูกบันทึกจริง)';

  @override
  String get previewMockExpenseCreated => 'โหมดพรีวิว: สร้างรายจ่ายจำลองแล้ว (ข้อมูลจะไม่ถูกบันทึกจริง)';

  @override
  String get noTransactionToSave => 'ไม่มีรายการให้บันทึก';

  @override
  String get updateCategoryPreferenceTitle => 'อัปเดตการตั้งค่าหมวดหมู่หรือไม่?';

  @override
  String updateCategoryPreferenceDescription(Object fromLabel, Object toLabel) {
    return 'ในอนาคต ต้องการให้รายการนี้บันทึกลงใน \"$toLabel\" แทนที่ \"$fromLabel\" โดยอัตโนมัติไหม?';
  }

  @override
  String get yes => 'ใช่';

  @override
  String get no => 'ไม่';

  @override
  String get preferenceUpdatedSuccessfully => 'อัปเดตการตั้งค่าเรียบร้อยแล้ว';

  @override
  String get preferenceUpdateFailed => 'อัปเดตการตั้งค่าไม่สำเร็จ';

  @override
  String get previewDeletionSkipped => 'โหมดพรีวิว: ข้ามการลบ (ข้อมูลนี้เป็นเพียงชุดข้อมูลทดสอบ)';

  @override
  String get previewRecurringUpdatedForDemo => 'โหมดพรีวิว: อัปเดตรายการประจำจำลองแล้ว';

  @override
  String get previewRecurringScheduledForDemo => 'โหมดพรีวิว: ตั้งค่ารายการประจำจำลองแล้ว';

  @override
  String get failedToSaveRecurringTransaction => 'ไม่สามารถบันทึกรายการประจำได้';

  @override
  String get onboardingPreviewTitle => 'สัมผัสประสบการณ์ Moneko';

  @override
  String get onboardingPreviewSubtitle => 'ลองเล่นแอปด้วยข้อมูลจำลอง เพื่อทดสอบฟีเจอร์ต่างๆ โดยไม่ต้องใช้เงินจริง';

  @override
  String get onboardingPreviewFeatureAiLogging => 'ลองจดรายจ่ายด้วย AI ในพื้นที่ปลอดภัย';

  @override
  String get onboardingPreviewFeatureExplore => 'สำรวจฟีเจอร์พ็อกเก็ต ข้อมูลเชิงลึก และบิลประจำ';

  @override
  String get onboardingPreviewFeatureSaveProgress => 'สร้างบัญชีภายหลังเพื่อบันทึกข้อมูลจริง';

  @override
  String get onboardingPreviewTakeTour => 'เริ่มทดลองใช้งาน';

  @override
  String get onboardingPreviewCreateAccountInstead => 'สร้างบัญชีเลยตอนนี้';

  @override
  String get onboardingPreviewBubbleAiLogging => 'จดรายจ่ายด้วย AI';

  @override
  String get onboardingPreviewBubbleSmartPockets => 'พ็อกเก็ตอัจฉริยะ';

  @override
  String get onboardingPreviewBubbleSharedSpaces => 'สเปซส่วนรวม';

  @override
  String get onboardingPreviewBubbleInsightfulCharts => 'กราฟวิเคราะห์ข้อมูล';

  @override
  String get onboardingPreviewBubbleWhatsappSync => 'ซิงค์ผ่าน WhatsApp';

  @override
  String get onboardingPreviewBubbleRecurringBills => 'จัดการบิลประจำ';

  @override
  String get settingsCustomCategoriesAction => 'ปรับแต่ง';

  @override
  String customCategoryDeleteConfirmation(Object name) {
    return 'ยืนยันการลบหมวดหมู่ \"$name\"?';
  }

  @override
  String customCategoriesLoadFailed(Object error) {
    return 'โหลดหมวดหมู่ไม่สำเร็จ: $error';
  }

  @override
  String get unhide => 'เลิกซ่อน';

  @override
  String get hide => 'ซ่อน';

  @override
  String get editCategory => 'แก้ไขหมวดหมู่';

  @override
  String get addCustomCategory => 'เพิ่มหมวดหมู่';

  @override
  String get customCategoryNameRequired => 'กรุณาใส่ชื่อหมวดหมู่';

  @override
  String get customCategoryNameTooLong => 'ชื่อหมวดหมู่ต้องยาวไม่เกิน 96 ตัวอักษร';

  @override
  String get customCategoryNameBackticksNotAllowed => 'ชื่อหมวดหมู่ห้ามมีเครื่องหมาย Backtick (`)';

  @override
  String get customCategoryNameControlCharsNotAllowed => 'ชื่อหมวดหมู่ห้ามมีอักขระควบคุม (Control Characters)';

  @override
  String get customCategoryNameReservedOther => 'คำว่า \"other\" ถูกสงวนไว้ ไม่สามารถนำมาใช้เป็นชื่อหมวดหมู่ได้';

  @override
  String get customCategoryNameLabel => 'ชื่อหมวดหมู่';

  @override
  String get customCategoryUpdated => 'อัปเดตหมวดหมู่เรียบร้อย';

  @override
  String get customCategoryUpdateFailed => 'อัปเดตไม่สำเร็จ โปรดตรวจสอบชื่อและข้อจำกัด 96 ตัวอักษร';

  @override
  String get customCategoryAddCta => 'เพิ่มหมวดหมู่';

  @override
  String get manualInputQuickActionLabel => 'กรอกข้อมูลเอง';

  @override
  String get onboardingQuestionHelpMost => 'คุณอยากให้เราช่วยเรื่องอะไรมากที่สุด?';

  @override
  String get onboardingQuestionWhoBudgetWith => 'ปกติคุณบริหารจัดการเงินร่วมกับใคร?';

  @override
  String get onboardingQuestionSplitBills => 'คุณมีการแชร์ค่าใช้จ่ายกับคนอื่นบ้างไหม?';

  @override
  String get onboardingQuestionMonthlyAmount => 'ในแต่ละเดือน คุณตั้งเป้าบริหารเงินประมาณเท่าไหร่?';

  @override
  String get onboardingQuestionHousing => 'ค่าที่พัก: คุณจ่ายค่าเช่าหรือผ่อนบ้านเดือนละเท่าไหร่?';

  @override
  String get onboardingQuestionUtilities => 'ค่าน้ำ ค่าไฟ อินเทอร์เน็ต ประมาณเดือนละเท่าไหร่?';

  @override
  String get onboardingQuestionDebtMinimums => 'ยอดจ่ายหนี้ขั้นต่ำในแต่ละเดือนคือเท่าไหร่?';

  @override
  String get onboardingQuestionSetAside => 'คุณต้องการเก็บเงินออมเดือนละเท่าไหร่?';

  @override
  String get onboardingQuestionEatOut => 'ปกติคุณทานข้าวนอกบ้านหรือสั่งเดลิเวอรี่บ่อยแค่ไหน?';

  @override
  String get onboardingQuestionSubscriptions => 'ค่าสมาชิกและบริการรายเดือนต่างๆ';

  @override
  String get onboardingQuestionPets => 'คุณมีสัตว์เลี้ยงไหม?';

  @override
  String get onboardingQuestionPetSpend => 'ค่าใช้จ่ายสำหรับสัตว์เลี้ยงประมาณเดือนละเท่าไหร่?';

  @override
  String get onboardingQuestionTransport => 'คุณเดินทางด้วยวิธีไหนเป็นหลัก?';

  @override
  String get onboardingQuestionDependents => 'คุณต้องดูแลค่าใช้จ่ายให้คนในครอบครัวหรือลูกไหม?';

  @override
  String get onboardingQuestionPlanAhead => 'มีเป้าหมายใหญ่ๆ ที่ต้องการวางแผนล่วงหน้าไหม?';

  @override
  String get onboardingQuestionBreathingRoom => 'ต้องการเหลือเงินสำรองไว้ใช้สบายๆ แค่ไหน?';

  @override
  String get onboardingPreviewTotal => 'งบประมาณรวมทั้งหมด';

  @override
  String get onboardingPreviewFixed => 'รายจ่ายคงที่คุณกรอกไว้';

  @override
  String get onboardingPreviewLeft => 'เหลือใช้รายวัน + เงินออม';

  @override
  String get onboardingPreviewFixedTooHigh => 'รายจ่ายคงที่สูงกว่างบรวม ลองเพิ่มงบรวมหรือลดรายจ่ายบางอย่างลงนะ';

  @override
  String get onboardingPreviewTightRemainder => 'งบที่เหลือดูจะตึงไปสำหรับการใช้ชีวิตประจำวัน ลองปรับเป้าหมายเงินออมหรือเพิ่มงบรวมดูนะ';

  @override
  String get importAutoMappedBanner => 'ระบบจับคู่คอลัมน์ให้คุณเรียบร้อยแล้ว';

  @override
  String get importReviewMapping => 'ตรวจสอบการจับคู่';

  @override
  String get importIssueInvalidDate => 'วันที่ไม่ถูกต้อง';

  @override
  String get importIssueInvalidAmount => 'จำนวนเงินไม่ถูกต้อง';

  @override
  String get importIssueMissingCurrency => 'ไม่ระบุสกุลเงิน';

  @override
  String get importIssueUnknownType => 'ไม่ระบุประเภท';

  @override
  String get importIssueLowConfidence => 'ความแม่นยำต่ำ';

  @override
  String get importDuplicateInFile => 'ซ้ำ (ภายในไฟล์)';

  @override
  String get importDuplicateInDb => 'ซ้ำ (มีอยู่ในระบบแล้ว)';

  @override
  String get importEditCurrencyHint => 'เช่น USD, THB';

  @override
  String get importEditTypeLabel => 'ประเภทรายการ';

  @override
  String importPartialSuccess(Object failed, Object succeeded) {
    return 'นำเข้าสำเร็จ $succeeded รายการ, ล้มเหลว $failed รายการ';
  }

  @override
  String importAllFailed(Object failed) {
    return 'การนำเข้าล้มเหลว: พบข้อผิดพลาด $failed รายการ';
  }

  @override
  String get monthlyBudgetHint => '15000';

  @override
  String get monthlyHousingAmount => 'ค่าที่พักรายเดือน';

  @override
  String get monthlyHousingAmountHint => '5000';

  @override
  String get monthlyUtilitiesAmount => 'ค่าสาธารณูปโภครายเดือน';

  @override
  String get monthlyUtilitiesAmountHint => '1000';

  @override
  String get debtMinimumPayments => 'ยอดจ่ายหนี้ขั้นต่ำ';

  @override
  String get debtMinimumPaymentsHint => '0';

  @override
  String get inputSource => 'แหล่งข้อมูล';

  @override
  String get analysisResult => 'ผลการวิเคราะห์';

  @override
  String get looksGood => 'ดูดีเลย!';

  @override
  String get importExpenses => 'นำเข้ารายจ่าย';

  @override
  String get selectApp => 'เลือกแอป';

  @override
  String get notUsingAnApp => 'ไม่ได้ใช้แอปอื่น';

  @override
  String get failedToReadFile => 'อ่านไฟล์ไม่สำเร็จ';

  @override
  String get fileTooLarge => 'ไฟล์มีขนาดใหญ่เกินไป (สูงสุด 15MB)';

  @override
  String get onboardingPreAuthBudgetTitle => 'ตั้งงบประมาณรายเดือนไว้ที่เท่าไหร่ดี?';

  @override
  String get onboardingPreAuthBudgetSubtitle => 'เราจะใช้ข้อมูลนี้สร้างร่างพ็อกเก็ตแรกให้คุณ';

  @override
  String get onboardingPreAuthHousingTitle => 'ค่าที่พักของคุณ';

  @override
  String get onboardingPreAuthHousingSubtitle => 'เราใช้ข้อมูลนี้เพื่อให้แน่ใจว่างบของคุณไม่ตึงจนเกินไป';

  @override
  String get onboardingPreAuthNotSureEstimate => 'ไม่แน่ใจ (ให้เราช่วยประเมิน)';

  @override
  String get onboardingPreAuthUtilitiesTitle => 'ค่าสาธารณูปโภคโดยประมาณ';

  @override
  String get onboardingPreAuthUtilitiesKnown => 'ฉันทราบยอดค่าน้ำค่านไฟรายเดือน';

  @override
  String get onboardingPreAuthUtilitiesUnknown => 'ไม่แน่ใจ (ใช้การประเมินจากระบบ)';

  @override
  String get onboardingPreAuthDebtTitle => 'ยอดจ่ายหนี้ขั้นต่ำ';

  @override
  String get onboardingPreAuthDebtSubtitle => 'รวมยอดจ่ายหนี้ขั้นต่ำต่อเดือน (ใส่ 0 หากไม่มีหนี้)';

  @override
  String get onboardingPreAuthCurrencyTitle => 'สกุลเงินที่คุณใช้เป็นประจำ?';

  @override
  String get onboardingPreAuthCurrencySelect => 'เลือกสกุลเงิน';

  @override
  String get onboardingPreAuthCurrencyChangeLater => 'คุณสามารถเปลี่ยนสกุลเงินได้ในภายหลัง';

  @override
  String get onboardingPreAuthCalculatingTitle => 'กำลังจัดสรรงบประมาณที่เหมาะกับคุณ...';

  @override
  String get onboardingPreAuthStarterTitle => 'แผนงบประมาณของคุณพร้อมแล้ว!';

  @override
  String get onboardingPreAuthStarterSubtitle => 'นี่คือร่างแผนแรกที่คุณปรับเปลี่ยนได้ตลอดเวลาในแอป';

  @override
  String get onboardingPreAuthStarterSliderHint => 'เลื่อนแถบหรือแตะจำนวนเงินเพื่อปรับยอด';

  @override
  String get onboardingPreAuthAlmostReadyTitle => 'เกือบเสร็จแล้ว';

  @override
  String get onboardingPreAuthAlmostReadySubtitle => 'บันทึกข้อมูลของคุณไว้เพื่อกลับมาดูได้ทุกเมื่อ';

  @override
  String get onboardingPreAuthSaveBudgetTitle => 'บันทึกงบประมาณของคุณ';

  @override
  String get onboardingPreAuthSaveBudgetSubtitle => 'เข้าสู่ระบบเพื่อจัดเก็บข้อมูลและซิงค์ใช้งานได้ทุกอุปกรณ์';

  @override
  String get onboardingPreAuthSaveBudgetConfirm => 'บันทึกงบของฉัน';

  @override
  String get onboardingPreAuthSaveBudgetPreview => 'ลองใช้งานโหมดพรีวิว';

  @override
  String get onboardingPreAuthAdjustBudgetTitle => 'ปรับแต่งงบประมาณ';

  @override
  String get onboardingPreAuthAdjustBudgetSubtitle => 'คุณสามารถแก้ไขทุกอย่างได้ในภายหลัง';

  @override
  String get onboardingPreAuthAdjustBudgetValidation => 'โปรดระบุจำนวนที่ถูกต้อง';

  @override
  String get onboardingQuestionHousingTitle => 'ที่พักปัจจุบันของคุณเป็นแบบไหน?';

  @override
  String get onboardingQuestionHousingMortgage => 'ผ่อนบ้าน/คอนโด';

  @override
  String get onboardingQuestionHousingRenting => 'เช่าบ้าน/หอพัก';

  @override
  String get onboardingQuestionHousingFamily => 'พักอาศัยกับครอบครัว';

  @override
  String get onboardingQuestionHousingOwn => 'บ้านส่วนตัว (ผ่อนหมดแล้ว)';

  @override
  String get onboardingQuestionSplitTitle => 'ปกติคุณหารค่าใช้จ่ายกับใครบ้างไหม?';

  @override
  String get onboardingQuestionSplitOften => 'เป็นประจำ';

  @override
  String get onboardingQuestionSplitSometimes => 'บางครั้ง';

  @override
  String get onboardingQuestionSplitRarely => 'นานๆ ครั้ง';

  @override
  String get onboardingQuestionSplitNever => 'ไม่เคยเลย';

  @override
  String get onboardingQuestionSubscriptionsTitle => 'คุณมีค่าบริการรายเดือน/สมาชิกไหม?';

  @override
  String get onboardingQuestionSubscriptionsMany => 'มีหลายอย่าง';

  @override
  String get onboardingQuestionSubscriptionsFew => 'มีนิดหน่อย';

  @override
  String get onboardingQuestionSubscriptionsNone => 'ไม่มีเลย';

  @override
  String get onboardingQuestionEatingOutTitle => 'คุณทานข้าวนอกบ้านบ่อยแค่ไหน?';

  @override
  String get onboardingQuestionStyleTitle => 'สไตล์การใช้เงินของคุณเป็นแบบไหน?';

  @override
  String get onboardingQuestionStyleStudent => 'งบนักเรียนนักศึกษา';

  @override
  String get onboardingQuestionStyleFreelancer => 'รายได้ไม่แน่นอนสไตล์ฟรีแลนซ์';

  @override
  String get onboardingQuestionStyleCommuter => 'เน้นการเดินทางทุกวัน';

  @override
  String get onboardingQuestionStyleFoodies => 'สายกินสายเที่ยว';

  @override
  String get onboardingQuestionGoalTitle => 'เป้าหมายการเงินหลักของคุณตอนนี้?';

  @override
  String get onboardingQuestionGoalBalanced => 'รักษาความสมดุล';

  @override
  String get onboardingQuestionGoalSave => 'เน้นการออมให้มากขึ้น';

  @override
  String get onboardingQuestionGoalDebt => 'เน้นการปลดหนี้';

  @override
  String get onboardingQuestionGoalTravel => 'เก็บเงินเที่ยว/ซื้อประสบการณ์';

  @override
  String get onboardingQuestionSavingsTitle => 'เป้าหมายเงินออมของคุณ?';

  @override
  String get onboardingQuestionSavingsFixed => 'ออมยอดเดิมเท่ากันทุกเดือน';

  @override
  String get onboardingQuestionSavingsPercent => 'ออมตามเปอร์เซ็นต์ของรายได้';

  @override
  String get onboardingQuestionSavingsNotSure => 'ยังไม่แน่ใจ';

  @override
  String get onboardingPostAuthLogExpenseTitle => 'สัมผัสความล้ำของ\nMoneko AI';

  @override
  String get onboardingPostAuthLogExpenseSubtitle => 'ลองบันทึกรายจ่ายแรกของคุณสิ! พิมพ์เป็นภาษาพูดหรือถ่ายรูปใบเสร็จ แล้ว AI จะจัดการให้เอง';

  @override
  String get onboardingPostAuthSourceAudioText => 'พูด หรือ พิมพ์';

  @override
  String get onboardingPostAuthSourceTakePhoto => 'ถ่ายรูป';

  @override
  String get onboardingPostAuthExpenseCaptured => 'บันทึกรายจ่ายเรียบร้อย!';

  @override
  String get onboardingPostAuthExpenseExtractedSingle => 'Moneko AI ดึงข้อมูลการจ่ายเงินของคุณสำเร็จแล้ว';

  @override
  String onboardingPostAuthExpenseExtractedMultiple(Object count) {
    return 'Moneko AI ตรวจพบ $count รายการจากข้อมูลของคุณ';
  }

  @override
  String onboardingPostAuthAiExtractionCount(Object count) {
    return 'ดึงข้อมูลโดย AI ($count รายการ)';
  }

  @override
  String get onboardingPostAuthExpenseLoggedInline => 'บันทึกเรียบร้อย!';

  @override
  String get onboardingPostAuthViewExtractionDetails => 'ดูรายละเอียดที่ AI ดึงมาได้';

  @override
  String get onboardingPostAuthImportTitle => 'นำเข้ารายจ่ายของคุณ\nจากแอปอื่น';

  @override
  String get onboardingPostAuthImportQuestion => 'ปัจจุบันคุณใช้แอปไหนบันทึกรายจ่าย?';

  @override
  String onboardingPostAuthImportingFrom(Object app) {
    return 'กำลังนำเข้าข้อมูลจาก $app';
  }

  @override
  String get onboardingPostAuthNotificationsTitle => 'รับการแจ้งเตือนก่อนที่จะ\nใช้เงินเกินงบ';

  @override
  String get onboardingPostAuthNotificationExampleTitle => 'แจ้งเตือนจาก Moneko';

  @override
  String get onboardingPostAuthNotificationExampleSubtitle => 'คุณใกล้จะใช้เงินถึงวงเงินที่ตั้งไว้แล้วนะ';

  @override
  String onboardingPostAuthImportSuccess(Object app, Object count) {
    return 'นำเข้า $count รายการจาก $app สำเร็จแล้ว';
  }

  @override
  String get onboardingPostAuthSkipLater => 'ไว้ทำทีหลัง';

  @override
  String get failedToSyncCurrency => 'ซิงค์การตั้งค่าสกุลเงินไม่สำเร็จ';

  @override
  String get currencyUpdatedSuccess => 'อัปเดตสกุลเงินสำเร็จ';

  @override
  String get missingUserSession => 'กรุณาเข้าสู่ระบบอีกครั้ง';

  @override
  String get invalidResponse => 'เกิดข้อผิดพลาด';

  @override
  String get unableToUpdateCurrency => 'ไม่สามารถอัปเดตสกุลเงินได้';

  @override
  String get lifetime => 'ตลอดชีพ';

  @override
  String get perMonth => '/เดือน';

  @override
  String get perYear => '/ปี';

  @override
  String get onboardingCarouselLogTitle => 'จดรายจ่ายได้จากทุกที่';

  @override
  String get onboardingCarouselLogDesc => 'จะจดผ่าน WhatsApp, Telegram, เสียง หรือรูปถ่าย ก็ทำได้ทันที';

  @override
  String get onboardingCarouselSnapTitle => 'ถ่ายรูปใบเสร็จ';

  @override
  String get onboardingCarouselSnapDesc => 'แค่แชะ! Moneko จะแกะรายการย่อยออกมาให้คุณอัตโนมัติ';

  @override
  String get onboardingCarouselShareTitle => 'แชร์ค่าใช้จ่ายเป็นเรื่องง่าย';

  @override
  String get onboardingCarouselShareDesc => 'ติดตามรายจ่ายที่แชร์กัน เห็นยอดตรงกัน และเคลียร์บิลได้รวดเร็ว';

  @override
  String get onboardingCarouselEnvelopeTitle => 'จัดงบแบบแบ่งซอง';

  @override
  String get onboardingCarouselEnvelopeDesc => 'ตั้งวงเงินในแต่ละหมวดหมู่ เพื่อการใช้จ่ายที่ไม่หลุดแผน';

  @override
  String get paywallErrorPurchaseCancelled => 'ยกเลิกการซื้อเรียบร้อยแล้ว';

  @override
  String get paywallErrorManagedInStore => 'กรุณาจัดการสมาชิกผ่าน App Store / Play Store';

  @override
  String get paywallErrorSharedSubscription => 'Apple ID นี้ใช้สมาชิกแบบแชร์ครอบครัว โปรดออกจากกลุ่มเพื่อจัดการส่วนตัว';

  @override
  String get paywallErrorTimedOut => 'การซื้อหมดเวลา โปรดลองอีกครั้ง';

  @override
  String get paywallErrorStoreUnavailable => 'สโตร์ไม่พร้อมใช้งาน โปรดลองอีกครั้งภายหลัง';

  @override
  String get paywallErrorVerificationFailed => 'ยืนยันการซื้อไม่สำเร็จ โปรดลองอีกครั้ง';

  @override
  String get paywallErrorGeneric => 'การซื้อล้มเหลว โปรดลองอีกครั้ง';

  @override
  String get paywallErrorNotActivated => 'ซื้อสำเร็จแล้วแต่ระบบยังไม่เปิดใช้งาน โปรดรีสตาร์ทแอป';

  @override
  String get paywallErrorVerificationFailedRestart => 'ซื้อสำเร็จแต่ยืนยันสถานะไม่ได้ โปรดรีสตาร์ทแอป';

  @override
  String get paywallPlanMonthlyTagline => 'ยืดหยุ่น ยกเลิกได้ตลอดเวลา';

  @override
  String get paywallPlanYearlyTagline => 'คุ้มค่าที่สุดสำหรับการใช้งานระยะยาว';

  @override
  String get paywallPlanLifetimeTagline => 'จ่ายครั้งเดียว ใช้งานได้ตลอดชีพ';

  @override
  String get paywallErrorLoadOptions => 'โหลดตัวเลือกสมาชิกไม่สำเร็จ';

  @override
  String get paywallErrorOpenSettings => 'ไม่สามารถเปิดหน้าตั้งค่าสมาชิกได้';

  @override
  String get paywallErrorStartCheckout => 'เข้าสู่หน้าชำระเงินไม่สำเร็จ';

  @override
  String get paywallErrorNoSession => 'ไม่พบเซสชันผู้ใช้งาน';

  @override
  String get paywallErrorNoCheckoutUrl => 'ไม่พบ URL สำหรับชำระเงิน';

  @override
  String get paywallInfoAlreadyOnPlan => 'คุณกำลังใช้งานแผนนี้อยู่แล้ว';

  @override
  String get paywallErrorStoreUnavailableShort => 'สโตร์ไม่พร้อมใช้งาน';

  @override
  String get paywallErrorMissingProductMapping => 'ไม่พบข้อมูลผลิตภัณฑ์สำหรับ iOS';

  @override
  String get paywallProcessingPurchase => 'กำลังประมวลผลการซื้อ...';

  @override
  String get paywallRedirectingCheckout => 'กำลังพาคุณไปยังหน้าชำระเงิน...';

  @override
  String get paywallRestoringPurchases => 'กำลังกู้คืนรายการที่เคยซื้อ...';

  @override
  String get paywallRestoreSuccess => 'กู้คืนสถานะสมาชิกสำเร็จแล้ว';

  @override
  String paywallRestoreFailed(Object error) {
    return 'กู้คืนไม่สำเร็จ: $error';
  }

  @override
  String get paywallManageSubscriptionPlayStore => 'จัดการการสมัครสมาชิกใน Play Store';

  @override
  String get paywallErrorManagedInPlayStore => 'คุณสมัครสมาชิกผ่าน Play Store โปรดจัดการที่นั่น';

  @override
  String get paywallOpenPlayStore => 'เปิด Play Store';

  @override
  String get paywallTitleSimple => 'การจัดการเงิน\nควรเป็นเรื่องง่าย';

  @override
  String get paywallTitleSubscribe => 'สมัครสมาชิกเลย';

  @override
  String get paywallSubtitleResubscribe => 'เลือกแผนเพื่อกลับมาใช้ฟีเจอร์พรีเมียมแบบจัดเต็ม';

  @override
  String get paywallPreviewApp => 'ลองใช้งานโหมดพรีวิว';

  @override
  String paywallTrialTerms(Object period, Object price) {
    return 'ฉันรับทราบว่าสิทธิ์ทดลองใช้ 7 วันจะต่ออายุอัตโนมัติที่ $price$period เว้นแต่จะยกเลิก';
  }

  @override
  String paywallSubTerms(Object period, Object price) {
    return 'สมาชิกจะต่ออายุอัตโนมัติที่ $price$period เว้นแต่จะยกเลิกล่วงหน้าอย่างน้อย 24 ชั่วโมงก่อนหมดรอบ';
  }

  @override
  String get paywallProcessing => 'กำลังดำเนินการ...';

  @override
  String get paywallStartTrial => 'เริ่มทดลองใช้ฟรี';

  @override
  String get paywallGetLifetime => 'ซื้อแบบตลอดชีพ';

  @override
  String get paywallSubscribe => 'สมัครสมาชิก';

  @override
  String get paywallRestorePurchase => 'กู้คืนการซื้อ';

  @override
  String get paywallTermsPrivacy => 'ข้อกำหนดและนโยบายความเป็นส่วนตัว';

  @override
  String get paywallYearlyTrial => 'ทดลองใช้ฟรี 30 วัน';

  @override
  String get paywallMonthlyTrial => 'ทดลองใช้ฟรี 7 วัน';

  @override
  String get paywallLifetimeSupport => 'จ่ายครั้งเดียว ใช้ได้ตลอดไป';

  @override
  String get paywallFamilySharing => 'รองรับ Family Sharing';

  @override
  String get paywallRatingSuffix => 'คะแนนรีวิว';

  @override
  String get paywallBenefit1 => 'จดรายจ่ายผ่านเสียง ข้อความ รูปภาพ หรือแชท';

  @override
  String get paywallBenefit2 => 'เพิ่มรายจ่ายได้รวดเร็วผ่าน WhatsApp และ Telegram';

  @override
  String get paywallBenefit3 => 'แชร์งบกับคนในบ้าน ข้อมูลอัปเดตเรียลไทม์';

  @override
  String get paywallBenefit4 => 'ระบบจัดการงบแบบแบ่งซอง ช่วยคุมรายจ่ายไม่ให้เกินตัว';

  @override
  String get paywallLovedBy => 'ถูกใจผู้ใช้กว่า 8,200+ คน';

  @override
  String get paywallBadgeSave50 => 'ประหยัด 50%';

  @override
  String get paywallBadgeLimited => 'จำกัดเวลา';

  @override
  String get pocketsCopyDialogTitle => 'คัดลอกพ็อกเก็ตจากเดือนที่แล้ว?';

  @override
  String get pocketsCopyDialogDesc => 'เราจะสร้างพ็อกเก็ตโดยใช้ชื่อ ไอคอน และงบประมาณเดิมจากเดือนที่แล้ว คุณสามารถแก้ไขได้ตลอดเวลา';

  @override
  String get pocketsCopyConfirm => 'คัดลอกพ็อกเก็ต';

  @override
  String get pocketsNewMonthBannerTitle => 'เดือนใหม่ เริ่มจัดการงบกัน!';

  @override
  String get pocketsNewMonthBannerSubtitle => 'ยังไม่ได้ตั้งพ็อกเก็ตสำหรับเดือนนี้เลย จะคัดลอกข้อมูลจากเดือนที่แล้วไหม?';

  @override
  String get pocketsCopyLastMonthAction => 'คัดลอกพ็อกเก็ตเดิม';

  @override
  String get pocketsCopyingAction => 'กำลังคัดลอกข้อมูล...';

  @override
  String pocketsUseLastMonthBudgetAction(Object amount) {
    return 'ใช้งบรวมเท่ากับเดือนที่แล้ว ($amount)';
  }

  @override
  String get pocketsSelectStrategy => 'เลือกรูปแบบการจัดการ';

  @override
  String get pocketsCustomizePockets => 'ปรับแต่งพ็อกเก็ต';

  @override
  String get bills => 'บิลและค่าใช้จ่าย';

  @override
  String get diningOut => 'กินข้าวนอกบ้าน';

  @override
  String get fun => 'ความบันเทิงและสันทนาการ';

  @override
  String get onboardingPreAuthSavingsTitle => 'เป้าหมายการออม';

  @override
  String get onboardingIntroSlide1Title => 'เรื่องเงินบางที\n**ก็ดูวุ่นวาย**';

  @override
  String get onboardingIntroSlide1Body => 'ทั้งบิล ทั้งค่าเช่า และค่ากิน\nรู้ตัวอีกที\nเงินก็หมดไปโดยไม่ทันตั้งตัว';

  @override
  String get onboardingIntroSlide2Title => 'ถึงจะพยายามจดแล้ว\nแต่เชื่อเถอะว่า\n**มีบางยอดที่คุณเผลอลืม**\nไปอย่างง่ายดาย';

  @override
  String get onboardingIntroSlide3Title => 'ไม่ใช่ว่าคุณ\nจัดการเงินไม่เก่งหรอก\nแค่**การตามจดทุกอย่าง**\nมันเหนื่อยเกินความจำเป็น';

  @override
  String get onboardingIntroSlide3Body => 'การต้องตามจดทุกสิ่งทุกอย่าง\nเป็นเรื่องที่น่าเบื่อและเหนื่อยเกินไป';

  @override
  String get onboardingIntroSlide4Title => 'การบันทึกรายจ่าย\nควรเป็นเรื่อง**ง่าย**';

  @override
  String get getStarted => 'เริ่มต้นใช้งาน';

  @override
  String get enterAMonthlyAmountToGenerateYourStartingPocketPlan => 'ระบุยอดเงินรายเดือนเพื่อสร้างแผนพ็อกเก็ตแรกของคุณ';

  @override
  String get addYourMonthlyAmountBeforeWeCanBuildYourPocketPlan => 'กรุณาระบุยอดเงินรายเดือนก่อนเพื่อสร้างแผนพ็อกเก็ต';

  @override
  String get increaseYourMonthlyTotalOrLowerOneOfTheFixedAmounts => 'ลองเพิ่มยอดงบรวม หรือปรับลดค่าใช้จ่ายคงที่บางอย่างลงนะ';

  @override
  String get yourFixedCostsAreHigherThanYourTotalIncreaseYourTotalOrLowerAFixedAmountToContinue => 'รายจ่ายคงที่สูงกว่างบรวม ลองปรับยอดรวมหรือรายจ่ายคงที่เพื่อไปต่อ';

  @override
  String get thisIsTightForDayToDaySpendingConsiderReducingSavingsDebtExtrasOrIncreasingYourTotal => 'งบที่เหลือดูจะตึงไปสำหรับการใช้ชีวิต ลองลดเป้าหมายเงินออมหรือเพิ่มงบรวมดูนะ';

  @override
  String get utilitiesIsEstimatedFromYourProfileYouCanFineTuneItAnytime => 'ค่าสาธารณูปโภคนี้เราประเมินจากโปรไฟล์ของคุณ คุณสามารถปรับแต่งได้ตลอดเวลา';

  @override
  String get housingIsEstimatedFromYourHousingSituationUpdateThisAmountOnceYouKnowIt => 'ค่าที่พักเราประเมินจากสถานะการอยู่อาศัยของคุณ อัปเดตยอดจริงได้เมื่อคุณทราบตัวเลขที่แน่นอน';

  @override
  String get categorySavingsFuture => 'เงินออม / อนาคต';

  @override
  String get categoryKidsDependents => 'ลูก / ผู้ที่อยู่ในอุปการะ';

  @override
  String get categorySharedBills => 'บิลส่วนกลาง';

  @override
  String get categoryEverydaySpending => 'ค่าใช้จ่ายประจำวัน';

  @override
  String get categoryTrueExpenses => 'รายจ่ายจำเป็น';

  @override
  String get categoryBuffer => 'เงินสำรองเผื่อฉุกเฉิน';

  @override
  String get categoryTravelEventFund => 'กองทุนท่องเที่ยว / กิจกรรม';

  @override
  String get categoryStreamingServices => 'สตรีมมิ่ง';

  @override
  String get categorySoftwareApps => 'แอปพลิเคชันและซอฟต์แวร์';

  @override
  String get categoryGymFitness => 'ยิมและฟิตเนส';

  @override
  String get categoryMemberships => 'ค่าสมาชิกต่างๆ';

  @override
  String get categoryVeterinary => 'ค่ารักษาสัตว์เลี้ยง';

  @override
  String get categoryAccommodation => 'ที่พักและโรงแรม';

  @override
  String get categoryEventsEntertainment => 'กิจกรรมและความบันเทิง';

  @override
  String get categoryClothing => 'เสื้อผ้าและเครื่องแต่งกาย';

  @override
  String get categoryElectronics => 'อุปกรณ์อิเล็กทรอนิกส์';

  @override
  String get categoryConvenienceStore => 'ร้านสะดวกซื้อ';

  @override
  String get deleteIncome => 'ลบรายรับ';

  @override
  String get paywallCompetitorPromoText => 'กำลังใช้งานแอปอื่นอยู่ใช่ไหม? ติดต่อเราที่ hello@moneko.io เพื่อรับส่วนลด 50% สำหรับแพ็กเกจตลอดชีพ!';

  @override
  String get connectSocialBannerTitle => 'เชื่อมต่อ Telegram หรือ WhatsApp';

  @override
  String get connectSocialBannerDescription => 'บันทึกข้อมูลได้ง่ายขึ้น เพียงโต้ตอบกับ AI ของเราผ่านแอปส่งข้อความที่คุณชอบ';

  @override
  String get connectSocialBannerButton => 'เชื่อมต่อ';

  @override
  String get connectSocialBottomSheetTitle => 'เลือกแอปส่งข้อความ';

  @override
  String get connectSocialBottomSheetDescription => 'เลือกแอปเพื่อเชื่อมต่อกับ AI ของเรา';

  @override
  String get telegramAppName => 'Telegram';

  @override
  String get whatsappAppName => 'WhatsApp';

  @override
  String get autoCapture => 'บันทึกอัตโนมัติ';

  @override
  String get autoCaptureDescription => 'บันทึกรายการธุรกรรมจาก Apple Wallet หรือการแจ้งเตือนของแอปธนาคารโดยอัตโนมัติ';

  @override
  String get grantNotificationAccess => 'อนุญาตการเข้าถึง';

  @override
  String get destinationSpace => 'พื้นที่ปลายทาง';

  @override
  String get legacySettingDetected => '(ตรวจพบการตั้งค่าแบบเก่า)';

  @override
  String get previewAccountDeletionDisabled => 'ตัวอย่าง: การลบบัญชีถูกปิดใช้งานในโหมดสาธิต';

  @override
  String get previewSignOutDisabled => 'ตัวอย่าง: การออกจากระบบถูกปิดใช้งานในโหมดสาธิต';

  @override
  String get applePayIntegration => 'การเชื่อมต่อ Apple Pay';

  @override
  String get autoTransactionCapture => 'บันทึกธุรกรรมอัตโนมัติ';

  @override
  String get signInAgainToSyncWalletCaptureCredentials => 'กรุณาลงชื่อเข้าใช้อีกครั้งเพื่อซิงค์ข้อมูลประจำตัวสำหรับการบันทึก Wallet';

  @override
  String get credentialsSyncedSuccessfully => 'ซิงค์ข้อมูลประจำตัวสำเร็จแล้ว';

  @override
  String get failedToSyncCredentials => 'ซิงค์ข้อมูลประจำตัวไม่สำเร็จ';

  @override
  String get couldNotOpenShortcutsApp => 'ไม่สามารถเปิดแอปคำสั่งลัดได้';

  @override
  String get chooseWhereAutoCapturedTransactionsWillBeSaved => 'เลือกที่เก็บรายการธุรกรรมที่บันทึกโดยอัตโนมัติ';

  @override
  String get failedToUpdateDestination => 'อัปเดตปลายทางไม่สำเร็จ';

  @override
  String get logTransactionsTo => 'บันทึกธุรกรรมไปยัง';

  @override
  String get applePaySync => 'ซิงค์ Apple Pay';

  @override
  String get startSetup => 'เริ่มการตั้งค่า';

  @override
  String get transactionDataStoredSecurely => 'ข้อมูลธุรกรรมของคุณถูกเก็บไว้อย่างปลอดภัยในบัญชีของคุณ และจะไม่ถูกขายเด็ดขาด';

  @override
  String get signInAgainToEnableNotificationCapture => 'กรุณาลงชื่อเข้าใช้อีกครั้งเพื่อเปิดใช้งานการบันทึกจากการแจ้งเตือน';

  @override
  String get couldNotPrepareNotificationCaptureOnThisDevice => 'ไม่สามารถเตรียมการบันทึกจากการแจ้งเตือนบนอุปกรณ์นี้ได้';

  @override
  String get failedToEnableNotificationCapture => 'เปิดใช้งานการบันทึกจากการแจ้งเตือนไม่สำเร็จ';

  @override
  String get enableAutoCapture => 'เปิดใช้งานการบันทึกอัตโนมัติ';

  @override
  String get supportedApps => 'แอปที่รองรับ';

  @override
  String get waitingForNotifications => 'กำลังรอการแจ้งเตือน...';

  @override
  String get grantAccessToSeeAppsHere => 'อนุญาตการเข้าถึงเพื่อดูแอปที่นี่';

  @override
  String get toggleAppsMonekoShouldMonitor => 'เลือกแอปที่ต้องการให้ Moneko ตรวจสอบ แอปใหม่จะปรากฏขึ้นโดยอัตโนมัติเมื่อมีการส่งการแจ้งเตือน';

  @override
  String get connectSupportedNotificationApps => 'เชื่อมต่อแอปการแจ้งเตือนที่รองรับกับ Moneko เพื่อให้การแจ้งเตือนธุรกรรมถูกบันทึกลงในพื้นที่ที่คุณเลือกโดยอัตโนมัติ';

  @override
  String get enableMonekoInsideAndroidSettings => 'เปิดใช้งาน Moneko ในการตั้งค่า Android';

  @override
  String get showSteps => 'แสดงขั้นตอน';

  @override
  String get chooseWhichNotificationsToRead => 'เลือกการแจ้งเตือนที่จะอ่าน';

  @override
  String get automaticCapture => 'บันทึกอัตโนมัติ';

  @override
  String get couldNotOpenNotificationSettings => 'ไม่สามารถเปิดการตั้งค่าการแจ้งเตือนได้';

  @override
  String get failedToUpdateAppSetting => 'อัปเดตการตั้งค่าแอปไม่สำเร็จ';

  @override
  String get androidSettingsWalkthrough => 'คำแนะนำการตั้งค่า Android';

  @override
  String get notificationAccessIsAlreadyEnabledForMoneko => 'Moneko ได้รับอนุญาตให้เข้าถึงการแจ้งเตือนแล้ว';

  @override
  String get goToSettingsNotificationsNotificationReadReplyAndControl => 'ไปที่ การตั้งค่า → การแจ้งเตือน → \"การอ่าน การตอบกลับ และการควบคุมการแจ้งเตือน\" เลือก Moneko แล้วเปิด อนุญาตการเข้าถึงการแจ้งเตือน';

  @override
  String get afterAccessIsGrantedTurnOnOnlyTheAppsYouWantMonekoToMonitor => 'หลังจากอนุญาตการเข้าถึงแล้ว ให้เปิดเฉพาะแอปที่คุณต้องการให้ Moneko ตรวจสอบในส่วนแอปที่รองรับ';

  @override
  String get secureStorageUnavailable => 'พื้นที่จัดเก็บข้อมูลที่ปลอดภัยไม่พร้อมใช้งาน';

  @override
  String get failedToUpdateSetting => 'อัปเดตการตั้งค่าไม่สำเร็จ';

  @override
  String get monekoExtractsMerchantAmountAndCurrencyWhenNotificationsArrive => 'Moneko จะดึงชื่อร้านค้า จำนวนเงิน และสกุลเงินเมื่อมีการแจ้งเตือนเข้ามา';

  @override
  String get configuration => 'การกำหนดค่า';

  @override
  String get notificationCaptureIsUnavailableOnThisDevice => 'การบันทึกการแจ้งเตือนไม่สามารถใช้งานได้บนอุปกรณ์นี้';

  @override
  String get monekoCannotSecurelyStoreBackgroundSyncCredentialsOnThisDevice => 'Moneko ไม่สามารถจัดเก็บข้อมูลประจำตัวสำหรับการซิงค์เบื้องหลังได้อย่างปลอดภัยบนอุปกรณ์นี้';

  @override
  String get followTheseScreensToTurnOnNotificationAccessForMoneko => 'ทำตามขั้นตอนเหล่านี้เพื่อเปิดใช้งานการเข้าถึงการแจ้งเตือนสำหรับ Moneko';

  @override
  String get tapGrantAccessOrOpenAndroidSettingsSoMonekoCanReadNotificationsInTheBackground => 'แตะ \'อนุญาตการเข้าถึง\' หรือเปิดการตั้งค่า Android เพื่อให้ Moneko สามารถอ่านการแจ้งเตือนในเบื้องหลังได้';

  @override
  String get grantAccess => 'อนุญาตการเข้าถึง';

  @override
  String get yourTransactionsAreAddedAutomatically => 'ธุรกรรมของคุณจะถูกบันทึกโดยอัตโนมัติ';

  @override
  String get test => 'ทดสอบ';

  @override
  String get openTheShortcutsApp => 'เปิดแอปคำสั่งลัด';

  @override
  String get openShortcutsAndTapTheAutomationsTabAtTheBottom => 'เปิดแอปคำสั่งลัดและแตะแถบ **การทำงานอัตโนมัติ** ที่ด้านล่าง';

  @override
  String get openShortcuts => 'เปิดคำสั่งลัด';

  @override
  String get createAPersonalAutomation => 'สร้างการทำงานอัตโนมัติส่วนบุคคล';

  @override
  String get tapPlusChooseWalletAndTapNextToContinue => 'แตะ **+** เลือก **Wallet** และแตะ **ถัดไป** เพื่อดำเนินการต่อ';

  @override
  String get addMonekoAction => 'เพิ่มการดำเนินการของ Moneko';

  @override
  String get tapNewBlankAutomationSearchMonekoAndSelectCaptureWalletTransaction => 'แตะ **การทำงานอัตโนมัติว่างใหม่** ค้นหา **Moneko** และเลือก **\"บันทึกรายการธุรกรรม Wallet\"**';

  @override
  String get mapAmountFromShortcutInput => 'กำหนดค่าจำนวนเงินจากข้อมูลเข้าของคำสั่งลัด';

  @override
  String get tapAmountChooseSelectVariableAndPickShortcutInputTapTheTokenAgainToSelectAmount => 'แตะ **จำนวนเงิน** เลือก **เลือกตัวแปร** และเลือก **ข้อมูลเข้าของคำสั่งลัด** แตะที่โทเค็นอีกครั้งเพื่อเลือก **จำนวนเงิน**';

  @override
  String get mapMerchantFromShortcutInput => 'กำหนดค่าร้านค้าจากข้อมูลเข้าของคำสั่งลัด';

  @override
  String get tapMerchantChooseSelectVariableAndPickShortcutInputTapTheTokenAgainToSelectMerchant => 'แตะ **ร้านค้า** เลือก **เลือกตัวแปร** และเลือก **ข้อมูลเข้าของคำสั่งลัด** แแตะที่โทเค็นอีกครั้งเพื่อเลือก **ร้านค้า**';

  @override
  String get mapCurrencyFromShortcutInput => 'กำหนดค่าสกุลเงินจากข้อมูลเข้าของคำสั่งลัด';

  @override
  String get tapCurrencyChooseSelectVariableAndPickShortcutInputSetTypeToCurrencyAmountAndSelectCurrencyCode => 'แตะ **สกุลเงิน** เลือก **เลือกตัวแปร** และเลือก **ข้อมูลเข้าของคำสั่งลัด** แตะที่โทเค็นอีกครั้ง เปลี่ยน **ประเภท** เป็น **จำนวนเงินตรา** แล้วเลือก **รหัสสกุลเงิน** จากนั้นการชำระเงินในต่างประเทศจะถูกบันทึกเป็นสกุลเงินที่คุณจ่ายจริง';

  @override
  String get saveAndReopen => 'บันทึกและเปิดใหม่อีกครั้ง';

  @override
  String get tapTheCheckIconTopRightToSaveThenTapTheAutomationYouJustCreatedToEditIt => 'แตะที่ **ไอคอนเครื่องหมายถูก** (มุมขวาบน) เพื่อบันทึก จากนั้นแตะการทำงานอัตโนมัติที่คุณเพิ่งสร้างขึ้นเพื่อแก้ไข';

  @override
  String get enableRunImmediately => 'เปิดใช้งาน ทำงานทันที';

  @override
  String get selectRunImmediatelySoTransactionsLogAutomaticallyWithoutNeedingConfirmation => 'เลือก **ทำงานทันที** เพื่อให้รายการธุรกรรมบันทึกโดยอัตโนมัติโดยไม่ต้องรอการยืนยัน';

  @override
  String get setUpApplePayIntegration => 'ตั้งค่าการเชื่อมต่อ Apple Pay';

  @override
  String get followTheseStepsInTheShortcutsApp => 'ทำตามขั้นตอนเหล่านี้ในแอปคำสั่งลัด';

  @override
  String get yourCredentialsAreStoredSecurelyInTheIosKeychainAndOnlyUsedToAuthenticateWithYourMonekoAccountMonekoNeverAccessesYourBankCardOrWalletDataDirectly => 'ข้อมูลประจำตัวของคุณถูกจัดเก็บอย่างปลอดภัยใน iOS Keychain และใช้เพื่อยืนยันตัวตนกับบัญชี Moneko ของคุณเท่านั้น Moneko จะไม่เข้าถึงข้อมูลธนาคาร บัตร หรือ Wallet ของคุณโดยตรง';

  @override
  String get watchTutorialVideo => 'ดูวิดีโอสอนการใช้งาน';

  @override
  String get allSettledUp => 'ชำระเงินเรียบร้อยแล้ว!';

  @override
  String get noPendingSettlements => 'ไม่มีรายการรอชำระ';

  @override
  String get onboardingIntroSlide5Title => 'ไม่พลาดทุกความเคลื่อนไหวทางการเงิน';

  @override
  String get onboardingIntroSlide5AppleBody => 'ติดตามการซื้อผ่าน Apple Pay ให้คุณโดยอัตโนมัติ';

  @override
  String get onboardingIntroSlide5AndroidBody => 'บันทึกข้อมูลจากการแจ้งเตือนของแอปธนาคารให้อัตโนมัติ';

  @override
  String get onboardingIntroCarouselTitle => 'หมดกังวลเรื่องเงิน';

  @override
  String get onboardingIntroCarouselSubtitle => 'เราช่วยบันทึกทุกอย่างให้คุณ โดยที่คุณไม่ต้องทำเอง';

  @override
  String get onboardingIntroCarouselSlide1Title => 'บันทึกรายจ่ายในแบบของคุณ';

  @override
  String get onboardingIntroCarouselSlide1Body => 'พิมพ์ด้วยเสียง แชท หรือรูปภาพ ที่เหลือเราจัดการให้';

  @override
  String get onboardingIntroCarouselSlide2Title => 'ถ่ายรูปใบเสร็จ เสร็จเลย';

  @override
  String get onboardingIntroCarouselSlide2Body => 'แค่ถ่ายรูป เราจะบันทึกทุกอย่างให้คุณ';

  @override
  String get onboardingIntroCarouselSlide3Title => 'หมดความสับสนเรื่องเงิน';

  @override
  String get onboardingIntroCarouselSlide3Body => 'ไม่ต้องคำนวณเอง ทุกอย่างจัดการให้อัตโนมัติ';

  @override
  String get onboardingIntroCarouselSlide4Title => 'คุมงบได้โดยไม่ต้องคิดมาก';

  @override
  String get onboardingIntroCarouselSlide4Body => 'เราจัดการค่าใช้จ่ายของคุณเป็นงบง่าย ๆ เพื่อให้คุณควบคุมได้';

  @override
  String get onboardingIntroGetMyPlan => 'เริ่มต้น';

  @override
  String get onboardingIntroAlreadyHaveAccount => 'ฉันมีบัญชีอยู่แล้ว';

  @override
  String get onboardingPreauthTestimonialTitle => 'เราพร้อมดูแลคุณ';

  @override
  String get onboardingPreauthTestimonialSubtitle => 'เรื่องเงินไม่จำเป็นต้องเครียด';

  @override
  String get onboardingPreparingProgressInitial => 'กำลังเตรียมบัญชีของคุณ...';

  @override
  String get onboardingPreparingProgressSavingPreferences => 'กำลังบันทึกการตั้งค่าของคุณ...';

  @override
  String get onboardingPreparingProgressApplyingDefaults => 'กำลังตั้งค่าสกุลเงินและค่าเริ่มต้น...';

  @override
  String get onboardingPreparingProgressFinalizing => 'กำลังตั้งค่าให้เสร็จสมบูรณ์...';

  @override
  String get onboardingPreparingProgressEssentialsFallback => 'กำลังสร้างแผนพื้นฐานจากค่าใช้จ่ายประจำของคุณ...';

  @override
  String get onboardingPreparingProgressErrorDashboard => 'ไม่สามารถสร้างหมวดเริ่มต้นได้ เปิดแดชบอร์ดเพื่อดำเนินการต่อ';

  @override
  String get onboardingPreparingProgressErrorRetry => 'เกือบเสร็จแล้ว แต่เกิดข้อผิดพลาดเล็กน้อย ลองอีกครั้ง';

  @override
  String get onboardingPreparingProgressReady => 'บัญชีของคุณพร้อมแล้ว';

  @override
  String get onboardingPreparingTitleError => 'ใกล้เสร็จแล้ว!';

  @override
  String get onboardingPreparingTitleDone => 'ตั้งค่าเสร็จแล้ว';

  @override
  String get onboardingPreparingTitleLoading => 'กำลังเตรียมบัญชี';

  @override
  String get onboardingPreparingBodyErrorDashboard => 'เริ่มต้นได้ดี แผนพื้นฐานของคุณพร้อมให้ปรับเพิ่มเติมแล้ว เปิดแดชบอร์ด แล้วเราจะแนะนำขั้นตอนถัดไป';

  @override
  String get onboardingPreparingBodyErrorRetry => 'ใกล้เสร็จแล้ว แตะ “ลองอีกครั้ง” แล้วเราจะตั้งค่าที่เหลือให้เสร็จ';

  @override
  String get onboardingPreparingBodyDone => 'เราได้ซิงก์ตัวเลือกของคุณและปรับการตั้งค่าให้เหมาะกับคุณเรียบร้อยแล้ว';

  @override
  String get onboardingPreparingBodyLoading => 'กรุณารอสักครู่ เรากำลังซิงก์ตัวเลือกของคุณและปรับการตั้งค่าให้เหมาะกับคุณ';

  @override
  String get onboardingPreparingCtaOpenDashboard => 'เปิดแดชบอร์ด';

  @override
  String get onboardingPreparingCtaTryAgain => 'ลองอีกครั้ง';

  @override
  String get paywallErrorPurchaseOwnedByAnotherAccount => 'การซื้อนี้เชื่อมกับบัญชี Moneko อื่นแล้ว';

  @override
  String get paywallPeriodMonth => '/เดือน';

  @override
  String get paywallPeriodYear => '/ปี';

  @override
  String get paywallStoreLabelApple => 'App Store';

  @override
  String get paywallStoreLabelPlay => 'Play Store';

  @override
  String get signInWithAppleLoading => 'กำลังเข้าสู่ระบบด้วย Apple...';

  @override
  String get signInWithAppleCta => 'เข้าสู่ระบบด้วย Apple';

  @override
  String get pocketsForecastRecurringSpentTitle => '';

  @override
  String get pocketsForecastRecurringSpentDescription => '';

  @override
  String get activatingFreeTrial => 'กำลังเปิดใช้งานการทดลองใช้ฟรี...';

  @override
  String get setupChecklist => 'รายการตั้งค่า';

  @override
  String leftToDo(Object count) {
    return 'เหลือ $count';
  }

  @override
  String get createAccountDescription => 'สมัครและเริ่มจัดการการเงินของคุณ';

  @override
  String get logExpense => 'บันทึกรายจ่าย';

  @override
  String get logExpenseDescription => 'บันทึกรายจ่ายแรกและติดตามการใช้เงิน';

  @override
  String get logNow => 'บันทึกตอนนี้';

  @override
  String get setRecurring => 'รายการประจำ';

  @override
  String get setRecurringDescription => 'ตั้งค่ารายรับรายจ่ายและติดตามอัตโนมัติ';

  @override
  String get setUp => 'ตั้งค่า';

  @override
  String get connectChat => 'เชื่อมต่อแชท';

  @override
  String get connectChatDescription => 'เชื่อมแอปแชทและคุยกับ AI';

  @override
  String get connect => 'เชื่อมต่อ';

  @override
  String get autoCaptureDescriptionIos => 'เปิด Apple Pay และบันทึกรายการอัตโนมัติ';

  @override
  String get autoCaptureDescriptionAndroid => 'เปิดการแจ้งเตือนและบันทึกรายการอัตโนมัติ';

  @override
  String get enable => 'เปิดใช้งาน';

  @override
  String get enableNotificationsSummary => 'เปิดการแจ้งเตือนเพื่อรับสรุปทุกครั้งที่มีการบันทึกการชำระเงิน';

  @override
  String get openSettingsToEnable => 'เปิดการตั้งค่าเพื่อเปิดใช้งาน';

  @override
  String get fromWallet => 'จากกระเป๋า';

  @override
  String get toWallet => 'ไปยังกระเป๋า';

  @override
  String get noWalletsYet => 'ยังไม่มีกระเป๋าเงิน';

  @override
  String get archiveThisWallet => 'ต้องการเก็บถาวรกระเป๋านี้หรือไม่?';

  @override
  String get archiveWalletDescription => 'คุณสามารถเก็บกระเป๋านี้เข้าที่เก็บถาวรได้ทุกเมื่อ เมื่อเก็บถาวรแล้ว กระเป๋านี้จะถูกซ่อนจากรายการที่ใช้งานอยู่ และจะไม่ถูกรวมในมูลค่าสุทธิของคุณ คุณสามารถกู้คืนได้ภายหลังในการตั้งค่า';

  @override
  String get walletArchived => 'เก็บถาวรกระเป๋าเรียบร้อยแล้ว';

  @override
  String get editWallet => 'แก้ไขกระเป๋าเงิน';

  @override
  String get addWallet => 'เพิ่มกระเป๋าเงิน';

  @override
  String get pleaseEnterWalletName => 'กรุณากรอกชื่อกระเป๋าเงิน';

  @override
  String get walletName => 'ชื่อกระเป๋าเงิน';

  @override
  String get walletColor => 'สีกระเป๋าเงิน';

  @override
  String get walletIcon => 'ไอคอนกระเป๋าเงิน';

  @override
  String get archivedWallets => 'กระเป๋าเงินที่เก็บถาวร';

  @override
  String get tapToManage => 'แตะเพื่อจัดการ';

  @override
  String get wallet => 'กระเป๋าเงิน';

  @override
  String attachmentLimitMessage(Object count) {
    return 'คุณสามารถแนบรูปภาพได้สูงสุด $count รูปต่อทิกเก็ต';
  }

  @override
  String get noWalletsYetAddFirst => 'ยังไม่มีกระเป๋าเงิน เพิ่มกระเป๋าเงินใบแรกของคุณ';

  @override
  String get restoreWallet => 'กู้คืนกระเป๋านี้หรือไม่?';

  @override
  String get restoreWalletDescription => 'กระเป๋านี้จะถูกย้ายกลับไปยังกระเป๋าที่ใช้งานอยู่ และสามารถใช้กับธุรกรรมในอนาคตได้';

  @override
  String get restore => 'กู้คืน';

  @override
  String get walletRestored => 'กู้คืนกระเป๋าแล้ว';

  @override
  String get historicalData => 'ข้อมูลย้อนหลัง';

  @override
  String get unableToOpenSubscriptionSettings => 'ไม่สามารถเปิดการตั้งค่าการสมัครสมาชิกได้';

  @override
  String get alreadyOnThisPlan => 'คุณใช้แผนนี้อยู่แล้ว';

  @override
  String get subscriptionStatusRestored => 'กู้คืนสถานะการสมัครสมาชิกแล้ว';

  @override
  String get failedToRestore => 'กู้คืนไม่สำเร็จ';

  @override
  String get subscriptionCancelled => 'ยกเลิกการสมัครสมาชิกแล้ว';

  @override
  String get couldNotOpenLink => 'ไม่สามารถเปิดลิงก์ได้';

  @override
  String get failedToUpdateRole => 'อัปเดตบทบาทไม่สำเร็จ';

  @override
  String get memberRemoved => 'นำสมาชิกออกแล้ว';

  @override
  String get failedToRemoveMember => 'นำสมาชิกออกไม่สำเร็จ';

  @override
  String get splitCreatedSuccessfully => 'สร้างการหารเรียบร้อยแล้ว!';

  @override
  String get errorCreatingSplit => 'เกิดข้อผิดพลาดในการสร้างการหาร';

  @override
  String get selectAtLeastOneTransaction => 'เลือกอย่างน้อย 1 ธุรกรรม';

  @override
  String get pleaseFixHighlightedItems => 'กรุณาแก้ไขรายการที่ไฮไลต์ไว้';

  @override
  String get failedToSaveIncome => 'บันทึกรายรับไม่สำเร็จ';

  @override
  String get importCompleted => 'นำเข้าเสร็จสมบูรณ์';

  @override
  String get none => 'ไม่มี';

  @override
  String get updatedFromWalletEditor => 'อัปเดตจากหน้าจัดการกระเป๋าเงิน';

  @override
  String get archive => 'เก็บถาวร';

  @override
  String get needTwoWalletsForTransfer => 'คุณต้องมีกระเป๋าอย่างน้อย 2 ใบเพื่อโอนเงิน';

  @override
  String get transfer => 'โอน';

  @override
  String get newWallet => 'กระเป๋าใหม่';

  @override
  String get connectBank => 'เชื่อมต่อธนาคาร';

  @override
  String get totalNetWorth => 'มูลค่าสุทธิรวม';

  @override
  String get swipeRightPreviousMonths => 'ปัดไปทางขวาเพื่อดูเดือนก่อนหน้า';

  @override
  String get primary => 'หลัก';

  @override
  String get balance => 'ยอดคงเหลือ';

  @override
  String get tapToViewDetails => 'แตะเพื่อดูรายละเอียด';

  @override
  String get walletNameExample => 'เช่น บัญชีกระแสรายวันหลัก';

  @override
  String get goalAmount => 'จำนวนเงินเป้าหมาย';

  @override
  String get primaryWallet => 'กระเป๋าหลัก';

  @override
  String get primaryWalletDescription => 'กระเป๋านี้จะถูกเลือกเป็นค่าเริ่มต้นสำหรับรายจ่ายใหม่';

  @override
  String get cannotTransferSameWallet => 'ไม่สามารถโอนไปยังกระเป๋าใบเดิมได้';

  @override
  String get tapToEditAmount => 'แตะเพื่อแก้ไขจำนวนเงิน';

  @override
  String get swapDirection => 'สลับทิศทาง';

  @override
  String get addNoteAboutTransfer => 'เพิ่มบันทึกสำหรับการโอนนี้';

  @override
  String get walletsNetWorthTourTitle => 'ติดตามมูลค่าสุทธิของคุณ';

  @override
  String get walletsNetWorthTourDescription => 'ดูมูลค่าสุทธิรวมของคุณจากทุกกระเป๋า พร้อมสรุปรายรับและรายจ่ายของแต่ละเดือน';

  @override
  String get walletsStackTourTitle => 'กระเป๋าเงินของคุณ';

  @override
  String get walletsStackTourDescription => 'แตะกระเป๋าใดก็ได้เพื่อขยายและดูรายละเอียด แตะอีกครั้งเพื่อเปิดหน้ากระเป๋าและดูรายการธุรกรรมทั้งหมด';

  @override
  String get walletsNewWalletTourTitle => 'เพิ่มกระเป๋าใหม่';

  @override
  String get walletsNewWalletTourDescription => 'สร้างกระเป๋าแบบกำหนดเองสำหรับเงินสด เงินออม หรือบัญชีใด ๆ ที่คุณต้องการติดตาม ตั้งเป้าหมายและดูความคืบหน้าได้เลย!';

  @override
  String get initialBalance => 'ยอดคงเหลือเริ่มต้น';

  @override
  String get freeTrial => 'ทดลองใช้ฟรี';

  @override
  String dayLeft(Object count) {
    return 'เหลืออีก $count วัน';
  }

  @override
  String daysLeft(Object count) {
    return 'เหลืออีก $count วัน';
  }

  @override
  String trialActiveUntilDate(String formattedDate) {
    return 'ทดลองใช้ Plus ได้ถึง $formattedDate';
  }

  @override
  String get upgrade => 'อัปเกรด';

  @override
  String get viewPlans => 'ดูแพ็กเกจ';

  @override
  String get dismiss => 'ปิด';

  @override
  String get merchant => 'ร้านค้า';

  @override
  String get addMerchant => 'เพิ่มร้านค้า';

  @override
  String get merchantOptional => 'ร้านค้า (ไม่บังคับ)';

  @override
  String get addSource => 'เพิ่มแหล่งที่มา';

  @override
  String get areYouSureYouWantToDeleteThisTransaction => 'คุณแน่ใจหรือไม่ว่าต้องการลบธุรกรรมนี้?';

  @override
  String get thisBankNeedsToBeReconnected => 'ต้องเชื่อมต่อธนาคารนี้ใหม่ก่อนจึงจะซิงค์ธุรกรรมต่อได้';

  @override
  String get applyToAllTransactions => 'ใช้กับทุกธุรกรรมหรือไม่?';

  @override
  String applyCategoryToAllDescription(Object count, Object newCategory, Object originalCategory) {
    return 'ใช้ \"$newCategory\" กับธุรกรรม $count รายการที่อยู่ในหมวด \"$originalCategory\" หรือไม่?';
  }

  @override
  String get applyToAll => 'ใช้กับทั้งหมด';

  @override
  String get onlyThisOne => 'เฉพาะรายการนี้';

  @override
  String get emailFileImport => 'บันทึกรายการผ่านอีเมล';

  @override
  String get emailFileImportDescription => 'ส่งต่อใบเสร็จการสั่งซื้อออนไลน์ของคุณ แล้วให้ Moneko บันทึกให้อัตโนมัติ';

  @override
  String get emailFileImportEnableSwitchTitle => 'รับใบเสร็จทางอีเมล';

  @override
  String get emailFileImportEnableSwitchSubtitle => '';

  @override
  String get emailFileImportAllowedSenders => 'ผู้ส่งที่อนุมัติแล้ว';

  @override
  String get emailFileImportAddSender => '';

  @override
  String get emailFileImportAddSenderTitle => 'เพิ่มผู้ส่งที่อนุมัติแล้ว';

  @override
  String get emailFileImportAddSenderDescription => 'Moneko สามารถประมวลผลใบเสร็จที่ส่งต่อมาจากอีเมลนี้ได้';

  @override
  String get emailFileImportAddSenderPlaceholder => 'name@example.com';

  @override
  String get emailFileImportInvalidEmail => 'กรุณากรอกอีเมลที่ถูกต้อง';

  @override
  String get emailFileImportEmailAlreadyAdded => 'อีเมลนี้ถูกเพิ่มแล้ว';

  @override
  String get emailFileImportEmailAdded => 'เพิ่มผู้ส่งที่อนุมัติแล้วเรียบร้อยแล้ว';

  @override
  String get emailFileImportEmailRemoved => 'ลบผู้ส่งที่อนุมัติแล้วเรียบร้อยแล้ว';

  @override
  String get emailFileImportDefaultSender => '';

  @override
  String get emailFileImportAddedSender => '';

  @override
  String get emailFileImportNoExtraSenders => '';

  @override
  String get emailFileImportRemoveSenderTitle => 'ลบผู้ส่งที่อนุมัติแล้ว';

  @override
  String emailFileImportRemoveSenderDescription(Object email) {
    return 'ลบ $email ออกจากรายชื่อผู้ส่งที่อนุมัติแล้วหรือไม่';
  }

  @override
  String get emailAddressCopied => 'คัดลอกอีเมลแล้ว';

  @override
  String get setup => 'ตั้งค่า';

  @override
  String get defaultSpace => 'สเปซเริ่มต้น';

  @override
  String get defaultWallet => 'กระเป๋าเงินเริ่มต้น';

  @override
  String get forwarding => 'การส่งต่อ';

  @override
  String get forwardingEmail => 'อีเมลสำหรับส่งต่อ';

  @override
  String get supportedFiles => 'ไฟล์ที่รองรับ';

  @override
  String get supportedFileTypes => 'PDF, CSV, XLS และ XLSX';

  @override
  String get privacyFooterMessage => 'เพื่อความปลอดภัยของคุณ Moneko จะประมวลผลเฉพาะไฟล์แนบจากผู้ส่งที่อนุมัติแล้วเท่านั้น';

  @override
  String get howItWorksSubtitle => 'ไม่ต้องกรอกเอง เพียงส่งต่อใบเสร็จ แล้ว Moneko จะจัดการที่เหลือให้';

  @override
  String get addApprovedSender => 'เพิ่มผู้ส่งที่อนุมัติแล้ว';

  @override
  String get addApprovedSenderDescription => 'เพิ่มอีเมลที่คุณใช้รับใบเสร็จจากการช้อปปิ้งเป็นผู้ส่งที่อนุมัติแล้ว เพื่อให้ Moneko ประมวลผลใบเสร็จที่ส่งต่อมาได้อย่างปลอดภัย';

  @override
  String get forwardReceiptEmail => 'ส่งต่ออีเมลใบเสร็จของคุณ';

  @override
  String get forwardReceiptEmailDescription => 'ซื้อของออนไลน์หรือมีรายรับเข้ามาใช่ไหม เพียงส่งต่อใบเสร็จมาให้เรา';

  @override
  String get processAutomatically => 'เราจะประมวลผลให้อัตโนมัติ';

  @override
  String get processAutomaticallyDescription => 'Moneko จะดึงข้อมูลสำคัญและบันทึกให้โดยอัตโนมัติ รองรับไฟล์แนบประเภท PDF, XLSX และ CSV';

  @override
  String get getNotifiedWhenReady => 'รับการแจ้งเตือนเมื่อพร้อมแล้ว';

  @override
  String get getNotifiedWhenReadyDescription => 'เมื่อประมวลผลเสร็จทั้งหมดและเพิ่มเข้าบัญชี Moneko ของคุณแล้ว เราจะส่งอีเมลยืนยันและการแจ้งเตือนไปยังโทรศัพท์ของคุณ';

  @override
  String get add => 'เพิ่ม';

  @override
  String get forwardReceiptDescription => 'ส่งต่อใบเสร็จออนไลน์ของคุณ\nเพื่อบันทึกอัตโนมัติ';

  @override
  String get walletCaptureOfflineTitle => 'ไม่มีอินเทอร์เน็ตขณะชำระเงินด้วย Apple Pay';

  @override
  String get walletCaptureOfflineDescription => 'ไม่ต้องกังวล Moneko จะบันทึกรายการธุรกรรมไว้ใน iPhone ของคุณ และจะซิงค์ให้อัตโนมัติเมื่อคุณเปิดแอปอีกครั้งเมื่อมีอินเทอร์เน็ต';

  @override
  String get currencyNotFound => 'ไม่พบสกุลเงิน';

  @override
  String get currencyNotFoundDescription => 'ติดต่อเราได้เลย และในระหว่างนี้สามารถใช้สกุลเงินอื่นไปก่อน ขณะที่เรากำลังเพิ่มการรองรับ';

  @override
  String get replace => 'แทนที่';

  @override
  String get plus => 'Plus';

  @override
  String get plusMonthly => 'Plus รายเดือน';

  @override
  String get plusYearly => 'Plus รายปี';

  @override
  String get activeLifetime => 'ใช้งานอยู่ • ตลอดชีพ';

  @override
  String get canceled => 'ยกเลิกแล้ว';

  @override
  String get pastDue => 'ค้างชำระ';

  @override
  String get trial => 'ทดลองใช้ฟรี';

  @override
  String get unknownFeature => 'ไม่ทราบฟีเจอร์';

  @override
  String get paywallBenefit5 => 'บันทึกค่าใช้จ่ายอัตโนมัติด้วยการส่งต่อใบเสร็จจากอีเมล';

  @override
  String get onboardingPreparingProgressFamilySharingRestored => 'กู้คืนสิทธิ์เข้าถึงผ่านการแชร์กันในครอบครัวแล้ว';

  @override
  String get onboardingPreparingTitleFamilySharingRestored => 'Moneko Plus แชร์ผ่านการแชร์กันในครอบครัว';

  @override
  String get onboardingPreparingBodyFamilySharingRestored => 'ข่าวดี! คุณสามารถใช้ Moneko Plus ผ่าน Apple Family Sharing ได้โดยไม่มีค่าใช้จ่ายเพิ่มเติม';

  @override
  String get onboardingPreparingProgressAppStoreRestored => 'กู้คืนการสมัครสมาชิก App Store แล้ว';

  @override
  String get onboardingPreparingTitleAppStoreRestored => 'กู้คืนการสมัครสมาชิก App Store แล้ว';

  @override
  String get onboardingPreparingBodyAppStoreRestored => 'ยินดีต้อนรับกลับ! กู้คืนการสมัครสมาชิก Moneko Plus ผ่าน App Store ให้กับบัญชีนี้แล้ว';

  @override
  String get paywallBenefit0 => 'สมัครครั้งเดียว ใช้ได้ทั้งครอบครัว';

  @override
  String get helpCenter => 'ศูนย์ช่วยเหลือ';

  @override
  String get autoSplit => 'แบ่งค่าใช้จ่ายอัตโนมัติ';

  @override
  String get autoSplitDescriptionOn => 'ค่าใช้จ่ายจะถูกแบ่งอัตโนมัติระหว่างสมาชิกทุกคน';

  @override
  String get autoSplitDescriptionOff => 'ค่าใช้จ่ายจะไม่ถูกแบ่งโดยอัตโนมัติ แต่ธุรกรรมที่เพิ่มในพื้นที่นี้จะยังคงมองเห็นได้สำหรับสมาชิกทุกคน';

  @override
  String get offlineGraceAccess => 'คุณออฟไลน์อยู่ แต่ยังใช้งานแอปต่อได้';

  @override
  String get subscriptionCheckTrouble => 'ไม่สามารถตรวจสอบการสมัครสมาชิกของคุณได้';

  @override
  String get offlineSyncMessage => 'คุณยังบันทึกรายจ่ายขณะออฟไลน์ได้ และข้อมูลทั้งหมดจะซิงก์เมื่อกลับมาออนไลน์';

  @override
  String get fullAccessRetryMessage => 'คุณยังใช้งานได้เต็มรูปแบบ ใช้แอปได้ตามปกติ แล้วเราจะลองใหม่ให้อัตโนมัติในเบื้องหลัง';

  @override
  String get retryNow => 'ลองอีกครั้งตอนนี้';

  @override
  String get managePlan => 'จัดการการสมัครสมาชิก';

  @override
  String get previewModeTitle => 'เปิดโหมดพรีวิว · ใช้เฉพาะข้อมูลตัวอย่าง';

  @override
  String get previewModeDescription => 'ความคืบหน้าของคุณจะไม่ถูกบันทึก สร้างบัญชีเพื่อเก็บการเปลี่ยนแปลงของคุณไว้';

  @override
  String get exitTour => 'ออกจากคำแนะนำ';

  @override
  String get previewModeCollapsed => 'โหมดพรีวิว · ข้อมูลจะไม่ถูกบันทึก';

  @override
  String get exit => 'ออก';

  @override
  String get howToPlayItSmart => 'วิธีวางแผนให้ฉลาด';

  @override
  String get movesToConsider => 'สิ่งที่ควรพิจารณา';

  @override
  String get monthVsLastMonth => 'เดือนนี้เทียบกับเดือนที่แล้ว';

  @override
  String get incomeChange => 'การเปลี่ยนแปลงของรายรับ';

  @override
  String get spendingChange => 'การเปลี่ยนแปลงของรายจ่าย';

  @override
  String get netCashFlow => 'กระแสเงินสดสุทธิ';

  @override
  String get watchFirst => 'ตรวจดูก่อน';

  @override
  String get cashFlow => 'กระแสเงินสด';

  @override
  String get netWorth => 'มูลค่าสุทธิ';

  @override
  String afterLabel(Object label) {
    return 'หลัง $label';
  }

  @override
  String get topMerchants => 'ร้านค้ายอดนิยม';

  @override
  String get aboutFinancialHealth => 'เกี่ยวกับสุขภาพทางการเงิน';

  @override
  String get financialHealthBody => 'สุขภาพทางการเงินรวมยอดใช้จ่ายรายวันที่ปลอดภัย ความเร็วในการใช้งบ บิลที่กำลังจะมาถึง และเงินสำรองที่คาดว่าจะเหลือสิ้นเดือน วงที่ต่ำกว่าจะชี้จุดแรกที่ควรปรับก่อนสิ้นเดือน';

  @override
  String get monthlyHealth => 'สุขภาพรายเดือน';

  @override
  String get patternCheck => 'ตรวจสอบรูปแบบ';

  @override
  String get budgetHealth => 'สุขภาพงบประมาณ';

  @override
  String get categoryMovement => 'ความเคลื่อนไหวของหมวดหมู่';

  @override
  String get recurringCommitment => 'ภาระผูกพันประจำ';

  @override
  String get concentration => 'การกระจุกตัว';

  @override
  String get safeSpend => 'ยอดใช้จ่ายที่ปลอดภัย';

  @override
  String get budgetPace => 'จังหวะการใช้งบ';

  @override
  String get billsCovered => 'บิลที่ครอบคลุมแล้ว';

  @override
  String get monthEndBuffer => 'เงินสำรองสิ้นเดือน';

  @override
  String get coveredAhead => 'ครอบคลุมล่วงหน้า';

  @override
  String get needsCashFlow => 'ต้องการกระแสเงินสด';

  @override
  String get monthlyReport => 'รายงานรายเดือน';

  @override
  String get runningBalanceTab => 'ยอดคงเหลือต่อเนื่อง';

  @override
  String get highlights => 'ไฮไลต์';

  @override
  String get showAll => 'แสดงทั้งหมด';

  @override
  String get noMerchantData => 'ไม่มีข้อมูลร้านค้า';

  @override
  String get merchantNamesWillAppearWhenAvailable => 'ชื่อร้านค้าจะแสดงเมื่อพร้อมใช้งาน';

  @override
  String get financialHealth => 'สุขภาพทางการเงิน';

  @override
  String get forecast => 'คาดการณ์';

  @override
  String get fromLastSnapshot => 'จากภาพรวมล่าสุด';

  @override
  String get safeToSpend => 'ใช้จ่ายได้อย่างปลอดภัย';

  @override
  String get spending => 'รายจ่าย';

  @override
  String get noSubscriptions => 'ไม่มีการสมัครสมาชิก';

  @override
  String get clear => 'ล้าง';

  @override
  String get recurringExpensesWillAppearHere => 'รายจ่ายประจำจะแสดงที่นี่';

  @override
  String get billCalendar => 'ปฏิทินบิล';

  @override
  String get noUpcomingBills => 'ไม่มีบิลที่กำลังจะมาถึง';

  @override
  String get noScheduledMoneyMovementRemainsThisMonth => 'เดือนนี้ไม่มีรายการเคลื่อนไหวเงินที่กำหนดไว้เหลืออยู่';

  @override
  String get aboutRecurringCosts => 'เกี่ยวกับค่าใช้จ่ายประจำ';

  @override
  String get recurringCostsBody => 'ค่าใช้จ่ายประจำคือภาระผูกพันแบบคงที่หรือเกิดซ้ำ การตรวจสอบร่วมกับปฏิทินบิลช่วยกันเงินไว้สำหรับสิ่งจำเป็นก่อนใช้จ่ายแบบยืดหยุ่น';

  @override
  String get ofSpending => 'ของรายจ่าย';

  @override
  String get noCategoryTrends => 'ไม่มีแนวโน้มตามหมวดหมู่';

  @override
  String get waiting => 'กำลังรอ';

  @override
  String get comparableSpendingWillAppearHere => 'รายจ่ายที่เปรียบเทียบได้จะแสดงที่นี่';

  @override
  String get movers => 'รายการที่เปลี่ยนแปลงมาก';

  @override
  String get currentSpendIs => 'รายจ่ายปัจจุบันคือ';

  @override
  String get aboutCategoryMovement => 'เกี่ยวกับความเคลื่อนไหวของหมวดหมู่';

  @override
  String get categoryMovementBody => 'ความเคลื่อนไหวของหมวดหมู่เปรียบเทียบเดือนนี้กับเดือนก่อนและค่าพื้นฐานในอดีต มีประโยชน์มากในการมองหารายจ่ายยืดหยุ่นที่เปลี่ยนไปก่อนจะกลายเป็นปัญหางบประมาณ';

  @override
  String dueSoonCount(Object count) {
    return 'ใกล้ครบกำหนด $count รายการ';
  }

  @override
  String get monthlyRecurring => 'เกิดซ้ำรายเดือน';

  @override
  String get dueIn14Days => 'ครบกำหนดใน 14 วัน';

  @override
  String get incomeShare => 'สัดส่วนของรายรับ';

  @override
  String get dueSoonCountLabel => 'จำนวนที่ใกล้ครบกำหนด';

  @override
  String get subscriptions => 'การสมัครใช้บริการ';

  @override
  String get recurringCommitmentBody => 'ใช้ส่วนนี้เพื่อตรวจสอบบิลคงที่ก่อนตัดสินใจว่ายอดไหนใช้จ่ายได้อย่างปลอดภัย รายการที่ใกล้ครบกำหนดสำคัญที่สุดเมื่อกระแสเงินสดตึงตัว';

  @override
  String get aboutSavings => 'เกี่ยวกับการออม';

  @override
  String get savingsBody => 'เงินออมคือรายรับลบรายจ่ายของเดือนนั้น หากคุณมีเป้าหมาย แถบความคืบหน้าจะแสดงความคืบหน้าในการเก็บเงิน และแถวรายละเอียดจะแสดงว่ามีเงินออมไปแล้วเท่าไรจากเป้าหมาย';

  @override
  String forecastAmount(Object amount) {
    return 'คาดการณ์ $amount';
  }

  @override
  String amountFromLastSnapshot(Object amount) {
    return '$amount จากภาพรวมล่าสุด';
  }

  @override
  String get previewScenarioBookmarked => 'ตัวอย่าง: บุ๊กมาร์กสถานการณ์ไว้สำหรับเดโมแล้ว (ยังไม่ได้บันทึก)';

  @override
  String get previewScenarioRemovalSkipped => 'ตัวอย่าง: ข้ามการลบสถานการณ์แล้ว (สำหรับเดโมเท่านั้น)';

  @override
  String get budgetUsed => 'งบประมาณที่ใช้ไป';

  @override
  String get budgetPlan => 'แผนงบประมาณ';

  @override
  String get needsAttention => 'ต้องตรวจสอบ';

  @override
  String get budgeted => 'ตั้งงบไว้แล้ว';

  @override
  String get unbudgeted => 'ไม่ได้ตั้งงบไว้';

  @override
  String get budgetOverIncome => 'งบประมาณ / รายรับ';

  @override
  String budgetRiskCount(Object atRisk, Object overBudget) {
    return 'เกินงบ $overBudget · เสี่ยง $atRisk';
  }

  @override
  String get lowWater => 'จุดต่ำสุด';

  @override
  String get firstShortfall => 'ขาดเงินครั้งแรก';

  @override
  String get budgetLeft => 'งบประมาณคงเหลือ';

  @override
  String get availableAfterMonthToDateSpending => 'ใช้ได้หลังหักยอดใช้จ่ายเดือนนี้จนถึงปัจจุบัน';

  @override
  String get billsAhead => 'บิลที่กำลังจะถึง';

  @override
  String scheduledCount(Object count) {
    return 'กำหนดไว้ $count รายการ';
  }

  @override
  String get expectedIncome => 'รายรับที่คาดไว้';

  @override
  String get beforeMonthEnd => 'ก่อนสิ้นเดือน';

  @override
  String get aboutSafeToSpend => 'เกี่ยวกับยอดที่ใช้ได้อย่างปลอดภัย';

  @override
  String get safeToSpendBody => 'ยอดที่ใช้ได้อย่างปลอดภัยคือจำนวนเงินต่อวันที่เหลือหลังกันเงินไว้สำหรับงบประมาณที่เหลือและบิลที่กำลังจะมาถึงแล้ว หากตัวเลขนี้ต่ำหรือติดลบ ควรหยุดค่าใช้จ่ายที่ยืดหยุ่นได้ก่อน';

  @override
  String get unusualActivity => 'กิจกรรมผิดปกติ';

  @override
  String get categoryPace => 'จังหวะการใช้จ่ายตามหมวดหมู่';

  @override
  String get aboutSpendingPace => 'เกี่ยวกับจังหวะการใช้จ่าย';

  @override
  String get spendingPaceBody => 'แถบสีแสดงงบประมาณที่ใช้ไป ส่วนเส้นบาง ๆ แสดงว่าเดือนนี้ผ่านไปแล้วแค่ไหน หากแถบเลยเส้นนั้น แปลว่าหมวดนี้ใช้เงินเร็วกว่าเวลาที่ผ่านไป';

  @override
  String get budgetHealthBody => 'ตรวจสอบหมวดที่เกินงบหรือใช้เร็วกว่าเวลาที่ผ่านไปในเดือนนี้ การลดค่าใช้จ่ายที่ยืดหยุ่นได้ในหมวดเหล่านี้จะเห็นผลเร็วที่สุด';

  @override
  String get budgetNotes => 'บันทึกงบประมาณ';

  @override
  String get aboutBudgetHealth => 'เกี่ยวกับสุขภาพงบประมาณ';

  @override
  String get budgetHealthNotesBody => 'สุขภาพงบประมาณเปรียบเทียบค่าใช้จ่ายแต่ละหมวดกับทั้งจำนวนงบที่ตั้งไว้และเวลาของเดือนที่ผ่านไป คำเตือนไม่ได้แปลว่าล้มเหลว แต่บอกว่าการปรับเล็กน้อยตรงไหนจะสำคัญที่สุด';

  @override
  String get savedMoneyThisMonth => 'เดือนนี้คุณออมเงินได้';

  @override
  String get usingYourBufferThisMonth => 'เดือนนี้คุณกำลังใช้เงินสำรอง';

  @override
  String get positiveCashFlowAddsRoomForBillsGoalsAndUnexpectedSpending => 'กระแสเงินสดเป็นบวกช่วยเพิ่มพื้นที่สำหรับบิล เป้าหมาย และค่าใช้จ่ายที่ไม่คาดคิด';

  @override
  String get negativeSavingsMeansSpendingIsHigherThanIncomeSoFarWatchFlexibleCategoriesAndUpcomingBillsFirst => 'เงินออมติดลบหมายความว่าตอนนี้รายจ่ายสูงกว่ารายได้ ให้ดูหมวดค่าใช้จ่ายที่ยืดหยุ่นได้และบิลที่กำลังจะถึงก่อน';

  @override
  String get incomeMinusSpending => 'รายรับลบรายจ่าย';

  @override
  String get savedThisMonth => 'ออมได้ในเดือนนี้';

  @override
  String get spendingIsMovingFast => 'การใช้จ่ายกำลังเพิ่มขึ้นเร็ว';

  @override
  String get aSmallAdjustmentHelps => 'ปรับเล็กน้อยก็ช่วยได้';

  @override
  String get budgetsNeedAttention => 'งบประมาณต้องตรวจสอบ';

  @override
  String get patternsChanged => 'รูปแบบการใช้จ่ายเปลี่ยนไป';

  @override
  String get availableToday => 'ใช้ได้วันนี้';

  @override
  String get holdSpending => 'ชะลอการใช้จ่าย';

  @override
  String get toWatch => 'ที่ต้องติดตาม';

  @override
  String get budgetsToWatch => 'งบประมาณที่ต้องติดตาม';

  @override
  String get noMovers => 'ไม่มีการเปลี่ยนแปลงเด่น';

  @override
  String get moreHistoryIsNeeded => 'ต้องมีประวัติเพิ่มเติม';

  @override
  String canSafelySpendPerDay(Object amount) {
    return 'คุณสามารถใช้ได้อย่างปลอดภัยวันละ $amount';
  }

  @override
  String safeToSpendCoversNextDays(Object count) {
    return 'จำนวนนี้ครอบคลุมอีก $count วันถัดไป หลังหักบิลที่กำหนดไว้ รายได้ที่คาดไว้ และงบประมาณที่เหลือแล้ว';
  }

  @override
  String alreadyCommittedEachMonth(Object amount) {
    return '$amount ถูกกันไว้เป็นค่าใช้จ่ายประจำทุกเดือนแล้ว';
  }

  @override
  String couldNotLoadMonthlyFinancialHealth(Object error) {
    return 'ไม่สามารถโหลดสุขภาพทางการเงินรายเดือนได้: $error';
  }

  @override
  String get month => 'เดือน';

  @override
  String couldNotLoadReport(Object error) {
    return 'ไม่สามารถโหลดรายงานได้: $error';
  }

  @override
  String forecastLabel(Object amount) {
    return 'คาดการณ์ $amount';
  }

  @override
  String get noProjectedLowDate => 'ไม่มีวันที่คาดว่าจะต่ำสุด';

  @override
  String get billsAppearCovered => 'ดูเหมือนว่าบิลจะครอบคลุมแล้ว';

  @override
  String get balanceMayGoNegative => 'ยอดคงเหลืออาจติดลบ';

  @override
  String daysRemainingLabel(Object count) {
    return 'เหลืออีก $count วัน';
  }

  @override
  String vsLastMonth(Object amount) {
    return '$amount เทียบกับเดือนที่แล้ว';
  }

  @override
  String vsPreviousPeriod(Object amount) {
    return '$amount เทียบกับช่วงก่อนหน้า';
  }

  @override
  String categoryNeedsAttention(Object category) {
    return '$category ต้องตรวจสอบ';
  }

  @override
  String categoriesNeedAttention(Object count) {
    return 'มี $count หมวดที่ต้องตรวจสอบ';
  }

  @override
  String rateLabel(Object value) {
    return 'อัตรา $value';
  }

  @override
  String get positiveForecast => 'คาดการณ์เป็นบวก';

  @override
  String get negativeForecast => 'คาดการณ์เป็นลบ';

  @override
  String get buildingRoom => 'กำลังสร้างพื้นที่เผื่อ';

  @override
  String get usingBuffer => 'กำลังใช้เงินสำรอง';

  @override
  String goalProgressDetail(Object current, Object needed, Object target) {
    return '$current / $target · ต้องการ $needed/เดือน';
  }

  @override
  String get moreHistoryNeeded => 'ต้องมีประวัติเพิ่มเติม';

  @override
  String get safeToSpendLabel => 'ยอดที่ใช้ได้อย่างปลอดภัย';

  @override
  String get spendingLabel => 'รายจ่าย';

  @override
  String get budgetLabel => 'งบประมาณ';

  @override
  String get savingsLabel => 'เงินออม';

  @override
  String get categoriesLabel => 'หมวดหมู่';

  @override
  String get recurringLabel => 'รายการประจำ';

  @override
  String get noBaseline => 'ไม่มีข้อมูลอ้างอิง';

  @override
  String higherThanComparison(Object percent) {
    return 'สูงกว่าค่าเปรียบเทียบ $percent%';
  }

  @override
  String lowerThanComparison(Object percent) {
    return 'ต่ำกว่าค่าเปรียบเทียบ $percent%';
  }

  @override
  String get monthOnTrack => 'เดือนนี้ของคุณโดยรวมยังเป็นไปตามแผน';

  @override
  String get spendingMovingFast => 'การใช้จ่ายของคุณค่อนข้างเร็วไปเล็กน้อย';

  @override
  String get monthNeedsAdjustment => 'เดือนนี้ของคุณต้องปรับเล็กน้อย';

  @override
  String get budgetsNeedAttentionDetail => 'มีบางงบประมาณที่ต้องตรวจสอบ';

  @override
  String get spendingPatternsReview => 'มีรูปแบบการใช้จ่ายที่ควรตรวจสอบ';

  @override
  String budgetUsageDetail(Object spentPercent, Object timePercent) {
    return 'ใช้ไป $spentPercent% เทียบกับเดือนที่ผ่านไป $timePercent%';
  }

  @override
  String get onExpectedPace => 'เป็นไปตามจังหวะที่คาดไว้';

  @override
  String get scheduled => 'กำหนดไว้แล้ว';

  @override
  String get buildingMonthlyReport => 'กำลังสร้างรายงานรายเดือน';

  @override
  String get checkingBudgetsTrends => 'กำลังตรวจสอบงบประมาณ แนวโน้ม และภาระผูกพันที่กำลังจะมาถึง';

  @override
  String get reportReady => 'รายงานพร้อมแล้ว';

  @override
  String preparingProgress(Object percent) {
    return 'กำลังเตรียม $percent%';
  }

  @override
  String get refreshingReport => 'กำลังรีเฟรชรายงาน';

  @override
  String lastSyncedLabel(Object time) {
    return 'ซิงค์ล่าสุด $time';
  }

  @override
  String get never => 'ไม่เคย';

  @override
  String get justNow => 'เมื่อสักครู่';

  @override
  String minutesAgo(Object count, Object plural) {
    return '$count นาทีที่แล้ว';
  }

  @override
  String hoursAgo(Object count, Object plural) {
    return '$count ชั่วโมงที่แล้ว';
  }

  @override
  String todayAtTime(Object time) {
    return 'วันนี้ เวลา $time';
  }

  @override
  String dateAtTime(Object date, Object time) {
    return '$date เวลา $time';
  }

  @override
  String percentOfSpending(Object amount, Object percent) {
    return '$percent% · $amount';
  }

  @override
  String spentUsedVsMonth(Object amount, Object spentPercent, Object timePercent) {
    return 'ใช้ไป $amount · ใช้ไป $spentPercent% เทียบกับเดือนที่ผ่านไป $timePercent%';
  }

  @override
  String get yourMonthMostlyOnTrack => 'เดือนนี้ของคุณโดยรวมยังเป็นไปตามแผน';

  @override
  String get spendingMovingLittleFast => 'การใช้จ่ายของคุณค่อนข้างเร็วไปเล็กน้อย';

  @override
  String get monthNeedsSmallAdjustment => 'เดือนนี้ของคุณต้องปรับเล็กน้อย';

  @override
  String get spendingPatternsToReview => 'มีรูปแบบการใช้จ่ายที่ควรตรวจสอบ';

  @override
  String youCanSafelySpendPerDay(Object amount) {
    return 'คุณสามารถใช้จ่าย $amount ต่อวันได้อย่างปลอดภัย';
  }

  @override
  String coversNextDaysAfterBills(Object days) {
    return 'นี่ครอบคลุม $days วันถัดไปหลังจากบิลที่กำหนดไว้ รายได้ที่คาดหวัง และงบประมาณที่เหลือ';
  }

  @override
  String get lastSynced => 'ซิงค์ล่าสุด';

  @override
  String get todayAt => 'วันนี้ เวลา';

  @override
  String preparing(Object percent) {
    return 'กำลังเตรียม $percent%';
  }

  @override
  String get at => 'เวลา';

  @override
  String get higher => 'สูงกว่า';

  @override
  String get lower => 'ต่ำกว่า';

  @override
  String categoryIsPercentDirection(Object direction, Object name, Object percent) {
    return '$name อยู่ที่ $percent $direction';
  }

  @override
  String percentDirectionThanComparison(Object direction, Object percent) {
    return '$percent $direction กว่าค่าเปรียบเทียบ';
  }

  @override
  String get minuteAgo => '1 นาทีที่แล้ว';

  @override
  String get hourAgo => '1 ชั่วโมงที่แล้ว';

  @override
  String hoursAgoCount(Object count) {
    return '$count ชั่วโมงที่แล้ว';
  }

  @override
  String savingsRatePercent(Object percent) {
    return 'อัตรา $percent';
  }

  @override
  String goalProgressNeeded(Object current, Object monthly, Object target) {
    return '$current / $target · ต้องการ $monthly/เดือน';
  }

  @override
  String committedEachMonth(Object amount) {
    return '$amount ถูกกันไว้เป็นค่าใช้จ่ายประจำทุกเดือนแล้ว';
  }

  @override
  String get week => 'สัปดาห์';

  @override
  String get sixMonths => '6 เดือน';

  @override
  String get year => 'ปี';

  @override
  String perDay(Object amount) {
    return '$amount/วัน';
  }

  @override
  String financialHealthSemanticsLabel(Object score, Object status) {
    return 'สรุปสุขภาพทางการเงิน $score จาก 100, $status';
  }

  @override
  String get oneBudgetToWatch => 'งบประมาณที่ต้องติดตาม 1 รายการ';

  @override
  String daysRemaining(Object count) {
    return 'เหลืออีก $count วัน';
  }

  @override
  String get and => 'และ';

  @override
  String get recentAverage => 'ค่าเฉลี่ยล่าสุด';

  @override
  String get samePointLastMonth => 'ช่วงเดียวกันของเดือนที่แล้ว';

  @override
  String get previousPeriodComparator => 'ช่วงก่อนหน้า';

  @override
  String categoryChangeThanComparator(Object category, Object change, Object comparator, Object direction) {
    return '$category $directionกว่า$comparator $change';
  }

  @override
  String categoryPercentChangeThanComparator(Object category, Object comparator, Object direction, Object percent) {
    return '$category $directionกว่า$comparator $percent%';
  }

  @override
  String monthlyReportSummaryWatch(Object currencyCode, Object forecastedBalance, Object safeToSpend, Object status, Object watchItems) {
    return 'เดือนนี้คุณอยู่ในสถานะ $status ยอดที่ใช้ได้อย่างปลอดภัยคือ $safeToSpend $currencyCode/วัน และคาดว่ายอดคงเหลือปลายเดือนจะอยู่ที่ $forecastedBalance $currencyCode ควรติดตาม $watchItems เพราะกำลังเพิ่มเร็วกว่าที่คาดไว้';
  }

  @override
  String monthlyReportSummaryReview(Object currencyCode, Object forecastedBalance, Object safeToSpend, Object status) {
    return 'เดือนนี้คุณอยู่ในสถานะ $status ยอดที่ใช้ได้อย่างปลอดภัยคือ $safeToSpend $currencyCode/วัน และคาดว่ายอดคงเหลือปลายเดือนจะอยู่ที่ $forecastedBalance $currencyCode ตรวจสอบการแจ้งเตือนค่าใช้จ่ายผิดปกติก่อนเพิ่มภาระผูกพันใหม่';
  }

  @override
  String monthlyReportSummaryKeep(Object currencyCode, Object forecastedBalance, Object safeToSpend, Object status) {
    return 'เดือนนี้คุณอยู่ในสถานะ $status ยอดที่ใช้ได้อย่างปลอดภัยคือ $safeToSpend $currencyCode/วัน และคาดว่ายอดคงเหลือปลายเดือนจะอยู่ที่ $forecastedBalance $currencyCode รักษาจังหวะการใช้จ่ายปัจจุบันและบิลที่กำหนดไว้โดยไม่ต้องเปลี่ยนแปลง';
  }

  @override
  String budgetPaceOverBudget(Object name) {
    return '$name เกินงบแล้ว ควรหยุดหรือลดหมวดนี้ในช่วงที่เหลือของเดือน';
  }

  @override
  String budgetPaceSpendingFast(Object name, Object spentPct, Object timePct) {
    return 'คุณใช้ $name ไปแล้ว $spentPct% แต่เดือนนี้เพิ่งผ่านไปเพียง $timePct%';
  }

  @override
  String budgetPaceNeedsAttention(Object name) {
    return '$name ต้องตรวจสอบ เพราะการใช้จ่ายเร็วกว่าจังหวะของเดือนเล็กน้อย';
  }

  @override
  String budgetPaceOnTrack(Object name) {
    return '$name เป็นไปตามจังหวะปัจจุบันของเดือน';
  }

  @override
  String get createSpaceToShareExpenses => 'สร้างพื้นที่สำหรับแชร์ค่าใช้จ่ายกับผู้อื่น';

  @override
  String get homeScreenWidgets => 'วิดเจ็ตหน้าจอโฮม';

  @override
  String get balancedMode => 'โหมดสมดุล';

  @override
  String get autoAdjustSubtitle => 'กระเป๋าอื่น ๆ จะปรับอัตโนมัติ เพื่อให้ยอดรวมยังอยู่ในงบประมาณ';

  @override
  String get manualAdjustSubtitle => 'กระเป๋าอื่น ๆ จะคงเดิม งบประมาณที่ไม่ได้ใช้จะยังไม่ถูกจัดสรร';

  @override
  String get previewPocketUpdated => 'ตัวอย่าง: อัปเดตกระเป๋าสำหรับเดโมแล้ว (ยังไม่ได้บันทึก)';

  @override
  String get previewPocketCreated => 'ตัวอย่าง: สร้างกระเป๋าสำหรับเดโมแล้ว (ยังไม่ได้บันทึก)';

  @override
  String get failedToCreateEnvelope => 'สร้างซองงบประมาณไม่สำเร็จ';

  @override
  String get previewPocketRemovalSkipped => 'ตัวอย่าง: ข้ามการลบกระเป๋าแล้ว (ข้อมูลเดโมเท่านั้น)';

  @override
  String get balancedManualModeTooltip => 'โหมดสมดุลจะกระจายงบประมาณที่เหลือไปยังกระเป๋าอื่น ๆ ส่วนโหมดกำหนดเองจะคงกระเป๋าอื่นไว้เหมือนเดิม และแสดงงบที่เหลือเป็นงบที่ยังไม่ได้จัดสรร';

  @override
  String get unassigned => 'ยังไม่ได้จัดสรร';

  @override
  String get manualMode => 'โหมดกำหนดเอง';

  @override
  String get previewSignOutDisabledInDemoMode => 'ตัวอย่าง: ไม่สามารถออกจากระบบได้ในโหมดสาธิต';

  @override
  String get previewResetFinancialDataDisabledInDemoMode => 'ตัวอย่าง: ไม่สามารถรีเซ็ตข้อมูลการเงินได้ในโหมดสาธิต';

  @override
  String get resetDataCannotBeUndone => 'รีเซ็ตข้อมูล (ไม่สามารถย้อนกลับได้)';

  @override
  String get resetDataConfirmationMessage => 'การดำเนินการนี้จะลบธุรกรรม งบประมาณ และประวัติข้อมูลเชิงลึกทั้งหมดของคุณอย่างถาวร นอกจากนี้ กระเป๋าเงินทั้งหมดจะถูกลบออก ยกเว้นกระเป๋าหลัก และยอดคงเหลือของกระเป๋าหลักจะถูกรีเซ็ตเป็น 0 พิมพ์ RESET เพื่อดำเนินการต่อ';

  @override
  String get resetData => 'รีเซ็ตข้อมูล';

  @override
  String get typeResetToConfirm => 'พิมพ์ RESET เพื่อยืนยัน';

  @override
  String get resettingFinancialData => 'กำลังรีเซ็ตข้อมูลการเงิน…';

  @override
  String get failedToResetFinancialData => 'ไม่สามารถรีเซ็ตข้อมูลการเงินได้';

  @override
  String failedToResetFinancialDataWithError(Object error) {
    return 'ไม่สามารถรีเซ็ตข้อมูลการเงินได้: $error';
  }

  @override
  String get resetSuccessful => 'รีเซ็ตสำเร็จ';

  @override
  String get yourDataHasBeenClearedPleaseRestart => 'ข้อมูลของคุณถูกล้างแล้ว โปรดรีสตาร์ทแอปเพื่อดำเนินการต่อ';

  @override
  String get restartNow => 'รีสตาร์ทตอนนี้';

  @override
  String unexpectedAvatarUpdateError(Object error) {
    return 'เกิดข้อผิดพลาดที่ไม่คาดคิดขณะอัปเดตรูปโปรไฟล์: $error';
  }

  @override
  String get couldNotOpenWidgetsHelp => 'ไม่สามารถเปิดหน้าช่วยเหลือวิดเจ็ตได้';

  @override
  String get couldNotOpenHelpCenter => 'ไม่สามารถเปิดศูนย์ช่วยเหลือได้';

  @override
  String get resetting => 'กำลังรีเซ็ต…';

  @override
  String get indonesia => 'อินโดนีเซีย';

  @override
  String get cuba => 'คิวบา';

  @override
  String get iran => 'อิหร่าน';

  @override
  String get northKorea => 'เกาหลีเหนือ';

  @override
  String get syria => 'ซีเรีย';

  @override
  String get converter => 'ตัวแปลง';

  @override
  String get currencyConverter => 'เครื่องมือแปลงสกุลเงิน';

  @override
  String requestFailed(Object status) {
    return 'เกิดข้อผิดพลาด ($status)';
  }

  @override
  String errorLoadingCurrencyPreferences(Object error) {
    return 'ไม่สามารถโหลดการตั้งค่าสกุลเงินได้: $error';
  }

  @override
  String errorSavingCurrencyOrder(Object error) {
    return 'ไม่สามารถบันทึกลำดับสกุลเงินได้: $error';
  }

  @override
  String get selectCurrencyFirst => 'กรุณาเลือกสกุลเงินก่อน';

  @override
  String failedToUpdatePreferredCurrency(Object error) {
    return 'ไม่สามารถอัปเดตสกุลเงินหลักได้: $error';
  }

  @override
  String get setAnotherCurrencyAsPrimary => 'กรุณาเลือกสกุลเงินหลักอื่นก่อน';

  @override
  String get baseCurrencyTooltip => 'ยอดรวมและงบประมาณทั้งหมดจะแสดงเป็นสกุลเงินหลักของคุณโดยค่าเริ่มต้น';

  @override
  String get base => 'หลัก';

  @override
  String get makeBase => 'ตั้งเป็นสกุลเงินหลัก';

  @override
  String get manageCurrencies => 'จัดการสกุลเงิน';

  @override
  String get searchCurrencies => 'ค้นหาสกุลเงิน…';

  @override
  String get noCurrenciesMatchSearch => 'ไม่พบสกุลเงิน';

  @override
  String get atLeastOneCurrencyVisible => 'ต้องแสดงอย่างน้อยหนึ่งสกุลเงินไว้เสมอ';

  @override
  String get saveVisibleCurrencies => 'บันทึกสกุลเงินที่แสดง';

  @override
  String get compareWithChatGPT => 'เปรียบเทียบด้วย ChatGPT';

  @override
  String get couldNotOpenChatGPTComparison => 'ไม่สามารถเปิดการเปรียบเทียบด้วย ChatGPT ได้';

  @override
  String get security => 'ความปลอดภัย';

  @override
  String get appLock => 'ล็อกแอป';

  @override
  String get unlockMoneko => 'ปลดล็อก Moneko';

  @override
  String get changePasscode => 'เปลี่ยนรหัสผ่าน';

  @override
  String get lockTimeout => 'เวลาล็อกอัตโนมัติ';

  @override
  String get faceIdOrFingerprint => 'Face ID / ลายนิ้วมือ';

  @override
  String get appLockOnStatus => 'เปิด';

  @override
  String get appLockOffStatus => 'ปิด';

  @override
  String get appLockUnavailable => 'ไม่พร้อมใช้งาน';

  @override
  String get appLockTimeoutImmediately => 'ทันที';

  @override
  String get appLockTimeoutAfterThirtySeconds => 'หลังจาก 30 วินาที';

  @override
  String get appLockTimeoutAfterOneMinute => 'หลังจาก 1 นาที';

  @override
  String get appLockTimeoutAfterFiveMinutes => 'หลังจาก 5 นาที';

  @override
  String get appLockTimeoutUpdated => 'อัปเดตเวลาล็อกแอปแล้ว';

  @override
  String get useBiometrics => 'ใช้ข้อมูลชีวมิติ';

  @override
  String get useFaceIdOrFingerprintTitle => 'ใช้ Face ID หรือลายนิ้วมือไหม';

  @override
  String get useFaceIdOrFingerprintDescription => 'ปลดล็อก Moneko ได้เร็วขึ้นด้วยข้อมูลชีวมิติของอุปกรณ์ คุณยังใช้รหัสผ่านได้ทุกเมื่อ';

  @override
  String get useBiometricsAction => 'ใช้ข้อมูลชีวมิติ';

  @override
  String get notNow => 'ไม่ใช่ตอนนี้';

  @override
  String get biometricUnlockEnabled => 'เปิดการปลดล็อกด้วยชีวมิติแล้ว';

  @override
  String get biometricUnlockDisabled => 'ปิดการปลดล็อกด้วยชีวมิติแล้ว';

  @override
  String get biometricUnlockNotEnabled => 'ยังไม่ได้เปิดการปลดล็อกด้วยชีวมิติ';

  @override
  String get biometricUnlockNotEnabledPasscodeSaved => 'ยังไม่ได้เปิดการปลดล็อกด้วยชีวมิติ รหัสผ่านของคุณยังถูกบันทึกไว้';

  @override
  String get enterYourPasscode => 'ป้อนรหัสผ่านของคุณ';

  @override
  String get tooManyAttemptsTryAgainShortly => 'ลองหลายครั้งเกินไป โปรดลองอีกครั้งในอีกสักครู่';

  @override
  String get forgotPasscodeSignOut => 'ลืมรหัสผ่านใช่ไหม ออกจากระบบ';

  @override
  String get couldNotSignOutTryAgain => 'ไม่สามารถออกจากระบบได้ โปรดลองอีกครั้ง';

  @override
  String get turnOffAppLock => 'ปิดล็อกแอป';

  @override
  String get createMonekoPasscode => 'สร้างรหัสผ่าน Moneko';

  @override
  String get confirmYourPasscode => 'ยืนยันรหัสผ่านของคุณ';

  @override
  String get enterCurrentPasscode => 'ป้อนรหัสผ่านปัจจุบัน';

  @override
  String get chooseNewPasscode => 'เลือกรหัสผ่านใหม่';

  @override
  String get confirmNewPasscode => 'ยืนยันรหัสผ่านใหม่';

  @override
  String get appLockIsOn => 'เปิดล็อกแอปแล้ว';

  @override
  String get passcodeChanged => 'เปลี่ยนรหัสผ่านแล้ว';

  @override
  String get appLockIsOff => 'ปิดล็อกแอปแล้ว';

  @override
  String get enterSixDigitsToProtectMoneko => 'ป้อนตัวเลข 6 หลักเพื่อปกป้อง Moneko บนอุปกรณ์นี้';

  @override
  String get enterSameSixDigitsAgain => 'ป้อนตัวเลข 6 หลักเดิมอีกครั้ง';

  @override
  String get verifyCurrentSixDigitPasscodeFirst => 'ยืนยันรหัสผ่าน 6 หลักปัจจุบันของคุณก่อน';

  @override
  String get enterNewSixDigitPasscode => 'ป้อนรหัสผ่าน 6 หลักใหม่';

  @override
  String get enterSameNewPasscodeAgain => 'ป้อนรหัสผ่านใหม่เดิมอีกครั้ง';

  @override
  String get appLockDisableRequiresPasscode => 'สามารถปิดล็อกแอปได้หลังจากยืนยันรหัสผ่านแล้วเท่านั้น';

  @override
  String get enterSixDigitsToContinue => 'ป้อนตัวเลข 6 หลักเพื่อดำเนินการต่อ';

  @override
  String get turningOffAppLock => 'กำลังปิดล็อกแอป...';

  @override
  String get checkingPasscode => 'กำลังตรวจสอบรหัสผ่าน...';

  @override
  String get turningOnAppLock => 'กำลังเปิดล็อกแอป...';

  @override
  String get changingPasscode => 'กำลังเปลี่ยนรหัสผ่าน...';

  @override
  String get incorrectPasscode => 'รหัสผ่านไม่ถูกต้อง';

  @override
  String get incorrectPasscodeSentence => 'รหัสผ่านไม่ถูกต้อง';

  @override
  String get tryAgainLater => 'ลองอีกครั้งภายหลัง';

  @override
  String get couldNotUpdateAppLock => 'ไม่สามารถอัปเดตล็อกแอปได้';

  @override
  String get couldNotVerifyPasscode => 'ไม่สามารถยืนยันรหัสผ่านได้';

  @override
  String get passcodesDoNotMatchCreateNewPasscode => 'รหัสผ่านไม่ตรงกัน สร้างรหัสผ่านใหม่';

  @override
  String get biometrics => 'ข้อมูลชีวมิติ';

  @override
  String get faceId => 'Face ID';

  @override
  String get touchId => 'Touch ID';

  @override
  String get faceUnlock => 'ปลดล็อกด้วยใบหน้า';

  @override
  String get fingerprint => 'ลายนิ้วมือ';

  @override
  String get irisScan => 'สแกนม่านตา';

  @override
  String get biometricUnlock => 'ปลดล็อกด้วยชีวมิติ';

  @override
  String useBiometricMethod(Object method) {
    return 'ใช้ $method';
  }

  @override
  String useBiometricMethodQuestion(Object method) {
    return 'ใช้ $method ไหม';
  }

  @override
  String unlockMonekoFasterWithBiometricMethod(Object method) {
    return 'ปลดล็อก Moneko ได้เร็วขึ้นด้วย $method คุณยังใช้รหัสผ่านได้ทุกเมื่อ';
  }

  @override
  String get or => 'หรือ';

  @override
  String get deviceBiometrics => 'ข้อมูลชีวมิติของอุปกรณ์';

  @override
  String get unlockMonekoFasterWith => 'ปลดล็อก Moneko ได้เร็วขึ้นด้วย';

  @override
  String get youCanStillUseYourPasscodeAnytime => 'คุณยังใช้รหัสผ่านได้ทุกเมื่อ';

  @override
  String get unlockMonekoWith => 'ปลดล็อก Moneko ด้วย';

  @override
  String get plusLockedTitle => 'สำหรับพรีเมียมเท่านั้น';

  @override
  String get plusLockedTrialTitle => 'พรีเมียมปลดล็อกฟีเจอร์นี้';

  @override
  String get plusLockedDescription => 'ยกระดับการติดตามการเงินของคุณไปอีกขั้นด้วยฟีเจอร์ Plus สุดพิเศษ';

  @override
  String get plusLockedTrialDescription => 'ช่วงทดลองใช้งานใกล้สิ้นสุดแล้ว ต่ออายุแพ็กเกจเพื่อใช้งานฟีเจอร์เหล่านี้ต่อไป';

  @override
  String get plusLockedViewPlansCta => 'เริ่มทดลองใช้ฟรี 7 วัน';

  @override
  String get plusLockedMaybeLaterCta => 'ไว้คราวหลัง';

  @override
  String get plusLockedCurrentBadge => 'ปัจจุบัน';

  @override
  String get plusLockedBankSync => 'ซิงก์ธนาคารผ่าน Plaid (รองรับธนาคารในสหรัฐฯ และแคนาดา)';

  @override
  String get plusLockedFreeCurrencies => '1';

  @override
  String get plusLockedSupportResponse => 'การตอบกลับของฝ่ายสนับสนุน';

  @override
  String get plusLockedStandardSupport => 'มาตรฐาน';

  @override
  String get prioritySupport => 'บริการช่วยเหลือแบบพิเศษ';

  @override
  String get discord => 'Discord';

  @override
  String get contactUs => 'ติดต่อเรา';

  @override
  String get contactUsDescription => 'คุณต้องการติดต่อเราผ่านช่องทางใด? หากต้องการรับการตอบกลับเร็วขึ้น เราแนะนำให้ใช้ Discord';

  @override
  String get couldNotOpenEmail => 'ไม่สามารถเปิดแอปอีเมลได้';

  @override
  String get couldNotOpenDiscord => 'ไม่สามารถเปิด Discord ได้';

  @override
  String get plusLockedPrioritySupport => 'พิเศษ';

  @override
  String get premiumLockedTitle => 'ปลดล็อก Premium';

  @override
  String get premiumLockedDescription => 'ยกระดับการติดตามการเงินของคุณไปอีกขั้นด้วยฟีเจอร์พรีเมียมสุดพิเศษ';

  @override
  String get premiumFeatureBankSync => 'เชื่อมต่อธนาคาร';

  @override
  String get premiumFeatureBankSyncDesc => 'เชื่อมต่อหลายบัญชีธนาคารอย่างปลอดภัย';

  @override
  String get premiumFeatureMultiCurrency => 'รองรับหลายสกุลเงิน';

  @override
  String get premiumFeatureMultiCurrencyDesc => 'ติดตามสกุลเงินต่างๆ ได้อย่างราบรื่น';

  @override
  String get premiumFeatureCurrencyConverter => 'ตัวแปลงสกุลเงิน';

  @override
  String get premiumFeatureCurrencyConverterDesc => 'อัตราแลกเปลี่ยนแบบเรียลไทม์ในหน้าหลัก';

  @override
  String get premiumFeatureSupport => 'บริการช่วยเหลือระดับพรีเมียม';

  @override
  String get premiumFeatureSupportDesc => 'รับความช่วยเหลือเบื้องต้นทันทีที่คุณต้องการ';

  @override
  String get premiumViewPlansCta => 'ดูแพ็กเกจ Premium';

  @override
  String get premiumMaybeLaterCta => 'ไว้คราวหลัง';

  @override
  String get plusLockedUpgradeToPlusEyebrow => 'ฟีเจอร์พรีเมียม';

  @override
  String get plusLockedFreeDescription => 'ฟีเจอร์นี้ใช้งานได้เฉพาะในพรีเมียมเท่านั้น อัปเกรดตอนนี้เพื่อปลดล็อก พร้อมรับอัตราแลกเปลี่ยนแบบเรียลไทม์ การซิงก์ธนาคาร เครื่องมือจัดการสกุลเงินขั้นสูง และการสนับสนุนแบบพิเศษ';

  @override
  String get plusLockedFeatureHeader => 'ฟีเจอร์';

  @override
  String get plusLockedRecommendedBadge => 'แนะนำ';

  @override
  String get plusLockedIncludedInPlus => 'รวมอยู่ใน Plus';

  @override
  String get plusLockedAiExpenseCapture => 'บันทึกรายจ่ายด้วย AI';

  @override
  String get plusLockedManualValue => 'ด้วยตัวเอง';

  @override
  String get plusLockedAiCaptureValue => 'เสียง ข้อความ รูปภาพ';

  @override
  String get plusLockedMessagingAppCapture => 'WhatsApp + Telegram';

  @override
  String get plusLockedEmailReceiptImport => 'นำเข้าใบเสร็จจากอีเมล';

  @override
  String get plusLockedSharedBudgets => 'สร้างพื้นที่';

  @override
  String get plusLockedTrialEyebrow => 'ทดลองใช้ฟรี 7 วัน';

  @override
  String get plusLockedTrialRetentionDescription => 'ช่วงทดลองใช้ฟรีช่วยให้คุณได้ลองใช้ Moneko แต่ฟีเจอร์นี้สงวนไว้สำหรับพรีเมียม อัปเกรดตอนนี้เพื่อปลดล็อกการจัดการสกุลเงินขั้นสูง การซิงก์ธนาคาร และการสนับสนุนที่รวดเร็วยิ่งขึ้น';

  @override
  String get plusLockedAfterTrialHeader => 'หลังหมดช่วงทดลอง';

  @override
  String get plusLockedKeepAccessBadge => 'ใช้งานต่อ';

  @override
  String get plusLockedKeepPlusAfterTrialCta => 'เริ่มทดลองใช้ฟรี 7 วัน';

  @override
  String get plusLockedTrialReviewPlansNote => 'คุณสามารถดูแพ็กเกจได้โดยที่ช่วงทดลองใช้ 7 วันยังคงมีผลอยู่';

  @override
  String get plusLockedPremiumFeatureEyebrow => 'ฟีเจอร์ Premium';

  @override
  String get plusLockedPremiumUpgradeTitle => 'อัปเกรดเป็นพรีเมียมเพื่อปลดล็อกฟีเจอร์นี้';

  @override
  String get plusLockedPremiumUpgradeDescription => 'ฟีเจอร์นี้ใช้งานได้เฉพาะในพรีเมียมเท่านั้น อัปเกรดตอนนี้เพื่อปลดล็อกการจัดการสกุลเงินขั้นสูง การซิงก์ธนาคาร อัตราแลกเปลี่ยนแบบเรียลไทม์ และการสนับสนุนแบบพิเศษ';

  @override
  String get plusLockedCurrentPlanBadge => 'แพ็กเกจปัจจุบันของคุณ';

  @override
  String get plusLockedSingleBaseCurrency => '1 สกุลเงินหลัก';

  @override
  String get plusLockedLiveExchangeRates => 'อัตราแลกเปลี่ยนเรียลไทม์';

  @override
  String get plusLockedWithin12Hours => 'ภายใน 12 ชม.';

  @override
  String get plusLockedViewPremiumPlansCta => 'เริ่มทดลองใช้ฟรี 7 วัน';

  @override
  String get plusLockedPremiumSupportWithin12HoursNote => 'การสนับสนุนระดับพรีเมียมมักจะตอบกลับภายใน 12 ชั่วโมง';

  @override
  String get enableNotificationsForPaymentSummary => 'เปิดการแจ้งเตือนเพื่อรับสรุปทุกครั้งที่มีการบันทึกการชำระเงิน';

  @override
  String get archivedWalletsWillAppearHere => 'กระเป๋าเงินที่เก็บถาวรจะแสดงที่นี่';

  @override
  String get currentPlan => 'แผนปัจจุบัน';

  @override
  String get current => 'ปัจจุบัน';

  @override
  String subscribeForPricePeriod(Object period, Object price) {
    return 'สมัครสมาชิกในราคา $price$period';
  }

  @override
  String get start7DaysFreeTrial => 'เริ่มทดลองใช้ฟรี 7 วัน';

  @override
  String get start7DayPremiumFreeTrial => 'เริ่มทดลองใช้ฟรีพรีเมียม 7 วัน';

  @override
  String get premiumWebDashboardDataExport => 'แดชบอร์ดเว็บพรีเมียมสำหรับจัดการและส่งออกข้อมูลทั้งหมด';

  @override
  String get encryptedReceiptPdfStorage => 'พื้นที่จัดเก็บแบบเข้ารหัสเฉพาะสำหรับใบเสร็จที่ส่งผ่านอีเมล พร้อมดาวน์โหลดได้จากแดชบอร์ดบนเว็บ';

  @override
  String get customerSupport => 'ฝ่ายช่วยเหลือ';

  @override
  String get lightMode => 'โหมดสว่าง';

  @override
  String availableInDuration(Object duration) {
    return 'ใช้งานได้ในอีก $duration';
  }

  @override
  String get backToWallets => 'กลับไปที่กระเป๋าเงิน';

  @override
  String get bankAccount => 'บัญชีธนาคาร';

  @override
  String get bankAlreadyConnected => 'เชื่อมต่อธนาคารแล้ว';

  @override
  String get bankAlreadyQueuedForPlaidRemoval => 'กำลังยกเลิกการเชื่อมต่อธนาคารนี้ จึงไม่มีรายการใหม่เข้ามา';

  @override
  String get bankConnectedInitialSyncPending => 'เชื่อมต่อธนาคารแล้ว รอการซิงค์ข้อมูลครั้งแรก';

  @override
  String get bankConnection => 'การเชื่อมต่อธนาคาร';

  @override
  String get bankConnectionNotConnectedYet => 'ยังไม่ได้เชื่อมต่อ';

  @override
  String get bankConnectionUnavailable => 'ไม่สามารถเชื่อมต่อธนาคารได้';

  @override
  String bankConnectionFailed(Object error) {
    return 'เชื่อมต่อธนาคารไม่สำเร็จ: $error';
  }

  @override
  String get bankConnectionFailedMissingSecurityState => 'เชื่อมต่อธนาคารไม่สำเร็จ: ขาดสถานะความปลอดภัย';

  @override
  String get bankConnectionsInYourCountryComingSoon => 'การเชื่อมต่อธนาคารในประเทศของคุณกำลังจะมาเร็วๆ นี้!';

  @override
  String get bankDisconnectPending => 'รอการยกเลิกการเชื่อมต่อธนาคาร';

  @override
  String get bankDisconnectQueuedDescription => 'กำลังยกเลิกการเชื่อมต่อธนาคาร อาจใช้เวลาสองสามนาที';

  @override
  String get bankDisconnectedSyncsDisabled => 'ยกเลิกการเชื่อมต่อธนาคารแล้ว รายการของคุณยังอยู่ใน Moneko';

  @override
  String get bankNeedsAttention => 'ธนาคารต้องการความสนใจ';

  @override
  String get bankNeedsAttentionBeforeSync => 'ธนาคารนี้ต้องได้รับการจัดการก่อนจึงจะซิงค์ได้ โปรดเชื่อมต่อธนาคารใหม่อีกครั้งแล้วลองใหม่';

  @override
  String get bankNeedsRepairBeforeSyncing => 'ต้องแก้ไขการเชื่อมต่อธนาคารนี้ก่อนจึงจะซิงค์ต่อได้';

  @override
  String get bankReconnectNotCompletedTryAgain => 'เชื่อมต่อธนาคารใหม่ไม่สำเร็จ โปรดลองอีกครั้ง';

  @override
  String get bankStillFinishingDisconnect => 'ธนาคารนี้ยังอยู่ระหว่างยกเลิกการเชื่อมต่อ โปรดรอให้การลบเสร็จสมบูรณ์ก่อนเชื่อมต่อใหม่อีกครั้ง';

  @override
  String get bankSyncStatusUnavailable => 'ไม่สามารถดูสถานะการซิงค์ธนาคารได้';

  @override
  String get bankUpdatesAvailable => 'มีอัปเดตจากธนาคาร';

  @override
  String get canada => 'แคนาดา';

  @override
  String get cannotRequestAnotherPlaidRefreshYet => 'เพิ่งรีเฟรชธนาคารนี้ไปไม่นาน โปรดลองอีกครั้งในภายหลัง';

  @override
  String get checkingBankConnectionStatusTryAgain => 'กำลังตรวจสอบสถานะการเชื่อมต่อธนาคาร โปรดลองอีกครั้งในสักครู่';

  @override
  String get checkingBankSync => 'กำลังตรวจสอบการซิงค์ธนาคาร...';

  @override
  String get chooseBankToDisconnect => 'เลือกธนาคารที่จะยกเลิกการเชื่อมต่อ';

  @override
  String get chooseBankToReview => 'เลือกธนาคารเพื่อตรวจสอบ';

  @override
  String get chooseBankToSync => 'เลือกธนาคารที่จะซิงค์';

  @override
  String get chooseBankingRegionAvailableSyncing => 'เลือกภูมิภาคของธนาคารเพื่อดูสถาบันที่พร้อมสำหรับการซิงค์ข้อมูล';

  @override
  String get chooseHowYouWantToAddThisWallet => 'เลือกวิธีที่คุณต้องการเพิ่มกระเป๋าเงินนี้';

  @override
  String get connectBankAccountAutomaticSyncing => 'เชื่อมต่อบัญชีธนาคารเพื่อซิงค์ข้อมูลอัตโนมัติ';

  @override
  String get consentSecurity => 'ความยินยอมและ\nความปลอดภัย';

  @override
  String get consentSecurityDescription => 'คุณอาจต้องป้อนข้อมูลรับรองอีกครั้งหรือต่ออายุความยินยอม ทั้งนี้ขึ้นอยู่กับธนาคารของคุณ การเข้าสู่ระบบธนาคารของคุณจัดการโดย Plaid ไม่ใช่ Moneko';

  @override
  String get couldNotConnectThisBankRightNow => 'ไม่สามารถเชื่อมต่อธนาคารนี้ได้ในขณะนี้';

  @override
  String get couldNotDisconnectThisBankRightNow => 'ไม่สามารถยกเลิกการเชื่อมต่อธนาคารนี้ได้ในขณะนี้';

  @override
  String get couldNotOpenTinkLink => 'ไม่สามารถเปิด Tink Link ได้';

  @override
  String get couldNotSyncThisBankRightNow => 'ไม่สามารถซิงค์ธนาคารนี้ได้ในขณะนี้';

  @override
  String get createWalletUpdateBalanceYourself => 'สร้างกระเป๋าเงินและอัปเดตยอดคงเหลือด้วยตัวคุณเอง';

  @override
  String daysShort(Object count) {
    return '$count วัน';
  }

  @override
  String get disconnect => 'ยกเลิกการเชื่อมต่อ';

  @override
  String get disconnectBank => 'ยกเลิกการเชื่อมต่อธนาคาร';

  @override
  String get disconnectBankDescription => 'จะไม่มีรายการใหม่จากธนาคารนี้เข้ามาอีก ทุกอย่างที่นำเข้ามาแล้วจะยังอยู่ใน Moneko';

  @override
  String get disconnectBankQuestion => 'ยกเลิกการเชื่อมต่อธนาคารไหม?';

  @override
  String get disconnectPending => 'รอการยกเลิกการเชื่อมต่อ';

  @override
  String get disconnectPlaidAccess => 'ยกเลิกการเข้าถึง Plaid';

  @override
  String get disconnectingBank => 'กำลังยกเลิกการเชื่อมต่อธนาคาร...';

  @override
  String get disconnectingRemovesPlaidAccess => 'การยกเลิกการเชื่อมต่อจะเป็นการลบการเข้าถึง Plaid สำหรับการเชื่อมต่อธนาคารหนึ่งบัญชี และป้องกันการซิงค์ข้อมูลในอนาคต';

  @override
  String get duplicateBankConnectionDescription => 'บัญชีธนาคารเหล่านั้นเชื่อมโยงใน Moneko แล้ว เราจะนำคุณกลับไปเพื่อให้คุณสามารถจัดการการเชื่อมต่อธนาคารที่มีอยู่แทนการสร้างรายการซ้ำ';

  @override
  String get effortlessTracking => 'ติดตาม\nอย่างง่ายดาย';

  @override
  String get effortlessTrackingDescription => 'เชื่อมต่อธนาคารเพื่อนำเข้ารายการธุรกรรมไปยังกระเป๋าเงินโดยอัตโนมัติ แทนที่จะต้องป้อนข้อมูลทั้งหมดด้วยตนเอง';

  @override
  String get failedToCreateLinkToken => 'สร้างลิงก์โทเค็นไม่สำเร็จ';

  @override
  String get failedToCreateTinkLink => 'สร้างลิงก์ Tink ไม่สำเร็จ';

  @override
  String failedToConnectBank(Object error) {
    return 'เชื่อมต่อธนาคารไม่สำเร็จ: $error';
  }

  @override
  String get failedToExchangeToken => 'แลกเปลี่ยนโทเค็นไม่สำเร็จ';

  @override
  String get failedToPrepareTinkBankConnection => 'เตรียมการเชื่อมต่อธนาคาร Tink ไม่สำเร็จ';

  @override
  String hoursMinutesShort(Object hours, Object minutes) {
    return '$hours ชม. $minutes นาที';
  }

  @override
  String hoursShort(Object count) {
    return '$count ชม.';
  }

  @override
  String get keepYourExistingWallets => 'เก็บกระเป๋าเงิน\nที่มีอยู่ไว้';

  @override
  String get keepYourExistingWalletsDescription => 'กระเป๋าเงินและรายการของคุณจะอยู่เหมือนเดิมทุกอย่าง';

  @override
  String lastSyncAgo(Object duration) {
    return 'ซิงค์ล่าสุดเมื่อ $duration ที่แล้ว';
  }

  @override
  String get lastSyncJustNow => 'ซิงค์ล่าสุดเมื่อสักครู่';

  @override
  String get lessThanOneMinuteShort => 'น้อยกว่า 1 นาที';

  @override
  String get manualPlaidRefreshPaidUsersOnly => 'ระหว่างทดลองใช้ฟรี รายการจากธนาคารจะอัปเดตเอง หากใช้แพ็กเกจแบบชำระเงิน คุณจะรีเฟรชเองได้ด้วย';

  @override
  String get manualSyncPullsLatestTransactions => 'การซิงค์ด้วยตนเองจะดึงข้อมูลธุรกรรมล่าสุดที่พร้อมใช้งานสำหรับธนาคารที่เชื่อมต่อหนึ่งแห่ง';

  @override
  String get manualTrackingAccount => 'บัญชีติดตามด้วยตนเอง';

  @override
  String minutesShort(Object count) {
    return '$count นาที';
  }

  @override
  String get missingBankConnectionData => 'ไม่มีข้อมูลการเชื่อมต่อธนาคาร';

  @override
  String get missingPlaidLinkToken => 'ขาดลิงก์โทเค็น Plaid';

  @override
  String get missingPlaidPublicToken => 'ขาดโทเค็นสาธารณะของ Plaid';

  @override
  String get missingTinkLinkUrl => 'ไม่มี URL ลิงก์ Tink';

  @override
  String get missingTinkConnectionPayload => 'ไม่มีข้อมูลการเชื่อมต่อ Tink';

  @override
  String get newBankAccountsAvailableToReview => 'มีบัญชีธนาคารใหม่พร้อมให้ตรวจสอบแล้ว';

  @override
  String get noConnectedBankAvailableForManualSync => 'ขณะนี้ไม่มีธนาคารที่เชื่อมต่อพร้อมสำหรับการซิงค์ด้วยตนเอง';

  @override
  String get noSupportedBankAccountsReturned => 'ไม่พบบัญชีธนาคารที่รองรับ';

  @override
  String get onlyTheAccountsYouPick => 'เฉพาะบัญชี\nที่คุณเลือกเท่านั้น';

  @override
  String get onlyTheAccountsYouPickDescription => 'Moneko นำเข้าเฉพาะบัญชีที่คุณแชร์เท่านั้น';

  @override
  String get openBankConnectionNeedsAttention => 'เปิดการเชื่อมต่อธนาคารที่ต้องการความสนใจเพื่อให้คุณสามารถแก้ไขการเข้าถึงหรือตรวจสอบบัญชีใหม่ที่พร้อมใช้งาน';

  @override
  String get preparingYourBankConnection => 'กำลังเตรียมการเชื่อมต่อธนาคารของคุณ...';

  @override
  String get privateSecure => 'ส่วนตัวและ\nปลอดภัย';

  @override
  String get privateSecureDescription => 'ข้อมูลของคุณได้รับการเข้ารหัสด้วยความปลอดภัยระดับธนาคาร เราจะไม่เห็นข้อมูลรับรองของคุณ และเข้าถึงได้แบบอ่านอย่างเดียวเท่านั้น';

  @override
  String get reconnectBank => 'เชื่อมต่อธนาคารใหม่';

  @override
  String get refreshRequestedPlaidWillNotify => 'กำลังตรวจหารายการใหม่จากธนาคารของคุณ รายการจะแสดงขึ้นมาเอง';

  @override
  String get refreshUnavailable => 'ไม่สามารถรีเฟรชได้';

  @override
  String get region => 'ภูมิภาค';

  @override
  String get repairYourBankConnection => 'แก้ไขการเชื่อมต่อ\nธนาคารของคุณ';

  @override
  String get repairYourBankConnectionDescription => 'ธนาคารของคุณขอให้ยืนยันการเชื่อมต่ออีกครั้ง ใช้เวลาเพียงครู่เดียว';

  @override
  String get requestingBankRefresh => 'กำลังขอรีเฟรชธนาคาร...';

  @override
  String get reviewAccounts => 'ตรวจสอบบัญชี';

  @override
  String get reviewBankUpdates => 'ตรวจสอบการอัปเดตจากธนาคาร';

  @override
  String get reviewNewBankAccounts => 'ตรวจสอบบัญชี\nธนาคารใหม่';

  @override
  String get reviewNewBankAccountsDescription => 'ธนาคารของคุณมีบัญชีใหม่ เลือกบัญชีที่คุณต้องการใช้ใน Moneko';

  @override
  String get searchCountry => 'ค้นหาประเทศ';

  @override
  String securedByProviderName(Object providerName) {
    return 'รักษาความปลอดภัยโดย $providerName';
  }

  @override
  String get secureReadOnly => 'ปลอดภัยและ\nอ่านได้อย่างเดียว';

  @override
  String get secureReadOnlyExistingConnectionDescription => 'การเชื่อมต่อธนาคารของคุณยังคงเข้ารหัสและอ่านได้อย่างเดียว กระเป๋าเงินที่มีอยู่จะไม่เปลี่ยนแปลง';

  @override
  String get selectCountry => 'เลือกประเทศ';

  @override
  String get selectRegion => 'เลือกภูมิภาค';

  @override
  String get syncBank => 'ซิงค์ธนาคาร';

  @override
  String get syncingYourBankData => 'กำลังซิงค์ข้อมูลธนาคารของคุณ...';

  @override
  String get syncNowAvailable => 'พร้อมซิงค์ข้อมูลแล้ว';

  @override
  String get syncUnavailable => 'ไม่สามารถซิงค์ได้';

  @override
  String get unitedStates => 'สหรัฐอเมริกา';

  @override
  String get walletNotLinkedToActiveBankConnection => 'กระเป๋าเงินนี้ไม่ได้เชื่อมโยงกับการเชื่อมต่อธนาคารที่ใช้งานอยู่';

  @override
  String get walletBalanceManagedByBank => 'ยอดคงเหลือของกระเป๋าเงินนี้มาจากธนาคารที่เชื่อมต่อไว้ จึงตั้งค่าที่นี่ไม่ได้';

  @override
  String get walletsForEachAccount => 'กระเป๋าเงินสำหรับ\nแต่ละบัญชี';

  @override
  String get walletsForEachAccountDescription => 'บัญชีธนาคารที่เชื่อมโยงแต่ละบัญชีจะมีกระเป๋าเงินของตัวเอง ดังนั้นยอดคงเหลือและประวัติการทำธุรกรรมจะถูกจัดระเบียบในที่ที่เหมาะสม';

  @override
  String youCannotSyncMoreThanOncePerDay(Object duration) {
    return 'คุณไม่สามารถซิงค์ข้อมูลได้มากกว่า 1 ครั้งในทุกๆ 24 ชั่วโมง โปรดลองอีกครั้งใน $duration';
  }

  @override
  String get pocketRolloverActivityTitle => 'ประวัติการทบยอด';

  @override
  String get pocketRolloverAvailableBudgetLabel => 'คงเหลือ';

  @override
  String get pocketRolloverBaseBudgetLabel => 'งบประมาณพื้นฐาน';

  @override
  String get pocketRolloverBreakdownTitle => 'รายละเอียดงบประมาณ';

  @override
  String get pocketRolloverCarryOverspendingLabel => 'ทบยอดที่ใช้เกิน';

  @override
  String get pocketRolloverOpeningLabel => 'ยอดยกมาเริ่มต้น';

  @override
  String get pocketRolloverSettingsTitle => 'ทบยอดงบประมาณที่เหลือ';

  @override
  String get pocketRolloverSummaryTitle => 'สรุปการทบยอดงบประมาณ';

  @override
  String get pocketRolloverHistoryTitle => 'ประวัติการทบยอด';

  @override
  String get pocketRolloverNextMonthTitle => 'ยอดทบไปเดือนหน้า';

  @override
  String get pocketRolloverLabel => 'ยอดทบ';

  @override
  String get pocketRolloverSpentLabel => 'ใช้จ่ายแล้ว';

  @override
  String get pocketRolloverRemainingLabel => 'คงเหลือ';

  @override
  String get pocketRolloverSummaryDescription => 'งบประมาณที่ใช้ได้รวมยอดทบมาจากรอบก่อนหน้าแล้ว';

  @override
  String get pocketRolloverCarryOverFromPreviousMonthLabel => 'ยอดยกมาจากเดือนที่แล้ว';

  @override
  String get pocketRolloverSettingsDescription => 'เงินที่เหลือจะถูกยกไปใช้ต่อในเดือนหน้า';

  @override
  String get pocketRolloverOverspendingEnabledDescription => 'ยอดใช้เกินจะถูกหักออกจากงบเดือนหน้า';

  @override
  String get pocketRolloverOverspendingDisabledDescription => 'ยอดใช้เกินจะไม่กระทบงบประมาณในเดือนหน้า';

  @override
  String get pocketRolloverOpeningDescription => 'ใช้เพื่อนำยอดคงเหลือของซองเงินเดิมเข้ามาใน Moneko';

  @override
  String get pocketRolloverMaximumLabel => 'ทบยอดสูงสุด';

  @override
  String get pocketRolloverUnlimitedPlaceholder => 'ไม่จำกัด';

  @override
  String get pocketRolloverInvalidCapError => 'โปรดระบุจำนวนทบยอดสูงสุดที่ถูกต้อง หรือเว้นว่างไว้หากไม่ต้องการจำกัด';

  @override
  String get pocketRolloverInvalidOpeningError => 'โปรดระบุยอดยกมาเริ่มต้นที่ถูกต้อง หรือเว้นว่างไว้หากต้องการให้เป็นศูนย์';

  @override
  String get pocketRolloverNegativeOpeningRequiresOverspendingError => 'โปรดเปิดการทบยอดที่ใช้เกินก่อนที่จะใช้ยอดยกมาแบบติดลบ';

  @override
  String get pocketRolloverNegativeNotCarriedDescription => 'ยอดใช้เกินจะไม่ถูกทบไป เดือนหน้าจะเริ่มต้นใหม่ด้วยงบประมาณพื้นฐาน';

  @override
  String get pocketRolloverCapLimitedDescription => 'ขีดจำกัดการทบยอดจะเป็นตัวกำหนดว่าคุณสามารถทบงบที่เหลือไปได้เท่าไร';

  @override
  String get pocketRolloverNoCarryExpectedDescription => 'ยังไม่มียอดทบที่คาดการณ์ไว้สำหรับเดือนนี้';

  @override
  String get pocketRolloverNextMonthDescription => 'เมื่อขึ้นเดือนใหม่ จำนวนเงินนี้จะถูกเพิ่มเข้าไปในงบประมาณพื้นฐาน';

  @override
  String pocketRolloverSettingsExample(Object currencySymbol) {
    return 'ตัวอย่าง: หากเดือนมิถุนายนมีงบ ${currencySymbol}400 และใช้ไป ${currencySymbol}350 เดือนกรกฎาคมจะเริ่มต้นด้วยยอดคงเหลือ ${currencySymbol}450 โดย Moneko จะยังคงแสดงงบประมาณพื้นฐาน ${currencySymbol}400 แยกไว้ต่างหาก';
  }

  @override
  String pocketRolloverCarryOverBadge(Object amount) {
    return 'ทบยอด $amount';
  }

  @override
  String pocketRolloverMoreCount(Object count) {
    return 'เพิ่มเติม +$count';
  }

  @override
  String pocketRolloverHistorySummary(Object base, Object rollover, Object spent) {
    return 'พื้นฐาน $base - ยอดทบ $rollover - ใช้จ่าย $spent';
  }

  @override
  String get pocketRolloverContributionTitle => 'ที่มาของยอดทบนี้';

  @override
  String get pocketRolloverContributionDescription => 'Moneko จะติดตามส่วนต่างๆ ของยอดทบที่คุณเหลืออยู่ เพื่อให้เห็นภาพรวมที่ชัดเจนเสมอ';

  @override
  String get pocketRolloverContributionEmpty => 'ยังไม่มียอดทบเข้ามาในเดือนนี้';

  @override
  String get pocketRolloverCapAdjustmentLabel => 'ปรับขีดจำกัด';

  @override
  String get pocketRolloverNegativeDroppedLabel => 'ไม่ทบยอดที่ใช้เกิน';

  @override
  String get pocketRolloverResetLabel => 'รีเซ็ตยอดทบ';

  @override
  String get pocketRolloverMissingMonthWarning => 'ประวัติงบประมาณนี้มีบางเดือนที่ขาดหายไป โปรดตรวจสอบไทม์ไลน์ก่อนที่จะนำยอดทบไปใช้';

  @override
  String pocketRolloverMonthLeftover(Object month) {
    return 'ยอดเหลือของ $month';
  }

  @override
  String pocketRolloverMonthOverspend(Object month) {
    return 'ยอดใช้เกินของ $month';
  }

  @override
  String plusLockedPlusAnnualMonthlyBadge(Object price) {
    return '$price/เดือน เรียกเก็บรายปี';
  }

  @override
  String get plusLockedInAppAiExpenseLogging => 'บันทึกรายจ่ายด้วย AI ในแอป';

  @override
  String get plusLockedHealthDetails => 'รายละเอียดรายงานสุขภาพการเงิน';

  @override
  String get plusLockedMainWidgetOnly => 'วิดเจ็ตหลักเท่านั้น';

  @override
  String get plusLockedAiScenarios => 'การจำลองสถานการณ์ด้วย AI';

  @override
  String get plusLockedWallets => 'กระเป๋าเงิน';

  @override
  String get plusLockedOnePrivateOneShared => '1 ส่วนตัว + 1 แชร์';

  @override
  String get plusLockedTwoWallets => '2 กระเป๋าเงิน';

  @override
  String expiredPlusBannerMessage(Object price) {
    return 'สมัครสมาชิกเริ่มต้น $price/เดือน เพื่อใช้สิทธิประโยชน์ Plus ต่อไป';
  }

  @override
  String get expiredSubscriptionMessage => 'แผน Plus ของคุณหมดอายุแล้ว สมัครสมาชิกเพื่อเพลิดเพลินกับสิทธิประโยชน์จาก Plus ต่อไป';

  @override
  String get trialWelcomeTitle => 'รับไปเลย! ใช้งาน Plus ฟรี 7 วัน';

  @override
  String get trialWelcomeSubtitle => 'เพลิดเพลินกับทุกฟีเจอร์ของ Plus ได้ฟรีตลอด 7 วันนับจากนี้ นี่คือสิ่งที่คุณสามารถทดลองใช้ได้:';

  @override
  String get trialWelcomeFeatureMessagingTitle => 'บันทึกรายจ่ายผ่าน Telegram และ WhatsApp';

  @override
  String get trialWelcomeFeatureMessagingBody => 'แค่ส่งต่อข้อความหรือใบเสร็จจากแอปแชทโปรดของคุณ แล้ว Moneko จะบันทึกให้โดยอัตโนมัติ';

  @override
  String get trialWelcomeFeatureEmailTitle => 'บันทึกใบเสร็จจากอีเมล';

  @override
  String get trialWelcomeFeatureEmailBody => 'เพียงส่งต่ออีเมลใบเสร็จ แล้ว Moneko จะช่วยดึงข้อมูลและบันทึกรายการของคุณให้เอง';

  @override
  String get trialWelcomeFeatureMultiCurrencyTitle => 'แสดงผลหลายสกุลเงิน';

  @override
  String get trialWelcomeFeatureMultiCurrencyBody => 'ติดตามการใช้จ่ายในหลายสกุลเงิน พร้อมอัตราแลกเปลี่ยนแบบเรียลไทม์';

  @override
  String get trialWelcomeFeatureInsightsTitle => 'ข้อมูลเชิงลึกขั้นสูง & การจำลอง';

  @override
  String get trialWelcomeFeatureInsightsBody => 'การวางแผนสถานการณ์จำลอง การคาดการณ์ยอดคงเหลือ และการวิเคราะห์ล่วงหน้า 30 วัน';

  @override
  String get trialWelcomeFaqHeader => 'สิ่งที่ควรรู้';

  @override
  String get trialWelcomeFaqNoChargeQuestion => 'ฉันจะถูกเรียกเก็บเงินเมื่อหมดช่วงทดลองใช้หรือไม่?';

  @override
  String get trialWelcomeFaqNoChargeAnswer => 'ไม่เลย เราจะไม่หักเงินจากคุณ คุณไม่ต้องทำอะไรทั้งสิ้น — สิทธิ์ทดลองใช้จะสิ้นสุดลงเองเมื่อครบกำหนด';

  @override
  String get trialWelcomeFaqAfterTrialQuestion => 'จะเกิดอะไรขึ้นหากฉันไม่สมัครสมาชิก?';

  @override
  String get trialWelcomeFaqAfterTrialAnswer => 'ไม่เป็นไรเลย! คุณยังสามารถใช้งาน Moneko ได้ฟรีตามปกติ โดยจะมีแค่บางฟีเจอร์ที่ถูกจำกัด สบายใจได้ ไม่มีข้อผูกมัดหรือค่าใช้จ่ายแอบแฝง';

  @override
  String get trialWelcomeCta => 'เริ่มต้นใช้งาน';

  @override
  String get onboardingHeardAboutTitle => 'คุณรู้จัก Moneko จากที่ไหน?';

  @override
  String get onboardingHeardAboutSubtitle => 'เลือกตัวเลือกที่ตรงที่สุด หากมาจากที่อื่น ให้เลือก \"อื่น ๆ\"';

  @override
  String get onboardingHeardAboutOtherHint => 'บอกเราหน่อยว่าที่ไหน';

  @override
  String get onboardingHeardAboutValidation => 'โปรดเลือกว่าคุณรู้จัก Moneko จากที่ไหน';

  @override
  String get onboardingHeardAboutSaveError => 'ไม่สามารถบันทึกคำตอบของคุณได้ โปรดลองอีกครั้ง';

  @override
  String get walletCreation => 'สร้างกระเป๋าเงิน';

  @override
  String get plusLockedLifetimeDiscountPromo => 'ข่าวดี! คุณมีสิทธิ์รับส่วนลด 50% สำหรับแผนตลอดชีพของเรา';

  @override
  String get plusLockedLifetimeDiscountClaim => ' เพื่อรับส่วนลดของคุณ';

  @override
  String get deleteWalletTitle => 'ลบกระเป๋าเงินนี้หรือไม่?';

  @override
  String get deleteWalletDescription => 'การดำเนินการนี้จะลบกระเป๋าเงิน รายการธุรกรรมทั้งหมด และบัญชีธนาคารที่เชื่อมโยงอย่างถาวร หากต้องการเก็บรายการธุรกรรมไว้ ให้ใช้ \"เก็บถาวร\" แทน การดำเนินการนี้ไม่สามารถย้อนกลับได้';

  @override
  String get deletingWallet => 'กำลังลบกระเป๋าเงิน…';

  @override
  String get walletDeleted => 'ลบกระเป๋าเงินแล้ว';

  @override
  String get deleteWalletFailed => 'ไม่สามารถลบกระเป๋าเงินนี้ได้ในขณะนี้';

  @override
  String get financialMonth => 'เดือนการเงิน';

  @override
  String get makeMonthMatchMoney => 'กำหนดเดือนให้ตรงกับรอบการเงินของคุณ';

  @override
  String get financialMonthIntroDescription => 'หากคุณเริ่มวางงบประมาณจากวันเงินเดือนออกแทนวันที่ 1 ของเดือน ให้เลือกวันที่ต้องการให้เดือนการเงินเริ่มต้น';

  @override
  String get yourCurrentFinancialMonth => 'เดือนการเงินปัจจุบันของคุณ';

  @override
  String get editFinancialMonthStartDay => 'เปลี่ยนวันเริ่มต้นเดือนการเงิน';

  @override
  String get treatDatesAsOneMonth => 'Moneko จะถือว่าช่วงเวลานี้เป็นหนึ่งเดือน';

  @override
  String get startFinancialMonthOn => 'วันเริ่มต้นเดือนการเงิน';

  @override
  String get choiceSavesOnSelectDay => 'ระบบจะบันทึกตัวเลือกทันทีเมื่อคุณเลือกวัน';

  @override
  String get whatThisChanges => 'สิ่งที่จะเปลี่ยนแปลง';

  @override
  String get monthlyBudgetsAndPockets => 'งบประมาณรายเดือนและกระเป๋างบประมาณ';

  @override
  String get dashboardTotalsAndMonthlyCharts => 'ยอดรวมบนแดชบอร์ดและกราฟรายเดือน';

  @override
  String get walletSummariesInsightsAndReports => 'สรุปกระเป๋าเงิน ข้อมูลเชิงลึก และรายงาน';

  @override
  String get savedTransactionsUnchangedNote => 'ธุรกรรมที่บันทึกไว้และวันที่ชำระเงินแบบประจำจะไม่เปลี่ยนแปลง Moneko จะเปลี่ยนเฉพาะวิธีจัดกลุ่มรายการตามเดือนเท่านั้น';

  @override
  String shortMonthNote(Object day) {
    return 'บางเดือนไม่มีวันที่ $day ในกรณีนั้น เดือนการเงินของคุณจะเริ่มในวันสุดท้ายของเดือนแทน';
  }

  @override
  String get serverRejectedFinancialMonthUpdate => 'เซิร์ฟเวอร์ปฏิเสธการอัปเดตเดือนการเงิน';

  @override
  String get couldNotUpdateFinancialMonth => 'ไม่สามารถอัปเดตเดือนการเงินได้ โปรดลองอีกครั้ง';

  @override
  String get financialMonthStart => 'วันเริ่มต้นเดือนการเงิน';

  @override
  String get financialMonthStartUpdated => 'อัปเดตวันเริ่มต้นเดือนการเงินแล้ว';

  @override
  String get financialMonthStartUpdateFailed => 'ไม่สามารถอัปเดตวันเริ่มต้นเดือนการเงินได้';

  @override
  String financialMonthStartDayLabel(Object day) {
    return 'วันที่ $day ของทุกเดือน';
  }

  @override
  String get supportContactOptionsDescription => 'ขอความช่วยเหลือจากชุมชน หรือส่งคำขอถึงทีมสนับสนุนของเราโดยตรง';

  @override
  String get askOnReddit => 'ถามใน Reddit';

  @override
  String get askOnRedditDescription => 'ถามชุมชน Moneko เพื่อรับคำตอบได้เร็วขึ้น';

  @override
  String get submitATicket => 'ส่งคำขอ';

  @override
  String get submitATicketDescription => 'ส่งรายละเอียดและภาพหน้าจอถึงทีมสนับสนุนของเราโดยตรง';

  @override
  String get socialMedia => 'โซเชียลมีเดีย';

  @override
  String get reddit => 'Reddit';

  @override
  String get couldNotOpenReddit => 'ไม่สามารถเปิด Reddit ได้';

  @override
  String get changelog => 'ประวัติการเปลี่ยนแปลง';

  @override
  String get balanceCarriedForward => 'ยอดคงเหลือยกมา';

  @override
  String get balanceCarriedForwardDescription => 'ยอดคงเหลือสะสมจากช่วงก่อนที่จะมีประวัติการชำระบัญชีแบบละเอียด';

  @override
  String get rateUs => 'ให้คะแนนแอป';

  @override
  String get plaidTransferOut => 'โอนออก';

  @override
  String get plaidTransferIn => 'โอนเข้า';

  @override
  String get plaidBankFee => 'ค่าธรรมเนียมธนาคาร';

  @override
  String get plaidSyncPreparing => 'กำลังเตรียมการเชื่อมต่อที่ปลอดภัย...';

  @override
  String get plaidSyncConnecting => 'กำลังเชื่อมต่อกับธนาคารของคุณ...';

  @override
  String get plaidSyncRetrieving => 'กำลังดึงรายการบัญชี...';

  @override
  String get plaidSyncSyncing => 'กำลังซิงค์ข้อมูลบัญชีอย่างปลอดภัย...';

  @override
  String get plaidSyncFinalizing => 'กำลังดำเนินการตั้งค่าให้เสร็จสมบูรณ์...';

  @override
  String get plaidSyncThisMightTakeAMoment => 'ขั้นตอนนี้อาจใช้เวลาสักครู่...';

  @override
  String paywallCommitmentName(Object months) {
    return 'ข้อผูกพัน $months เดือน';
  }

  @override
  String paywallCommitmentTerms(Object months) {
    return 'ชำระรายเดือนตลอดระยะเวลาผูกพัน $months เดือน ยกเลิกได้ทุกเมื่อเพื่อไม่ให้เริ่มรอบสัญญาใหม่';
  }

  @override
  String get paywallCommitmentHowItWorks => '';

  @override
  String get paywallCommitmentAnnualPlan => 'รายปี';

  @override
  String paywallCommitmentBilledMonthly(Object months) {
    return 'เรียกเก็บเงินรายเดือนเป็นเวลา $months เดือน';
  }

  @override
  String paywallCommitmentBilledMonthlyWithTotal(Object months, Object total) {
    return 'เรียกเก็บรายเดือนเป็นเวลา $months เดือน · รวม $total ตลอด $months เดือน';
  }

  @override
  String paywallCommitmentPaidUpfront(Object months) {
    return 'ชำระล่วงหน้าสำหรับ $months เดือน';
  }

  @override
  String paywallCommitmentPaidUpfrontWithTotal(Object months, Object total) {
    return 'ชำระล่วงหน้า: $total สำหรับ $months เดือน';
  }

  @override
  String get paywallCommitmentSavings => 'รับส่วนลดแบบรายปีโดยไม่ต้องชำระเงินเต็มจำนวนล่วงหน้า';

  @override
  String get paywallCommitmentHowItWorksSemantics => 'ดูวิธีการชำระรายเดือนของแผนรายปี';

  @override
  String get paywallCommitmentDetailsTitle => 'แผนรายปี ชำระรายเดือน';

  @override
  String get paywallCommitmentBillingTitle => 'วิธีการเรียกเก็บเงิน';

  @override
  String paywallCommitmentBillingBody(Object monthly, Object months, Object total) {
    return 'ระบบจะเรียกเก็บ $monthly ต่อเดือนเป็นเวลา $months เดือน รวมทั้งหมด $total ตลอดระยะเวลาผูกพัน คุณจะใช้งานฟีเจอร์ Plus ทั้งหมดได้ตลอดการสมัคร';
  }

  @override
  String get paywallCommitmentCancellationTitle => 'หากคุณยกเลิก';

  @override
  String paywallCommitmentCancellationBody(Object months) {
    return 'การยกเลิกจะป้องกันไม่ให้การสมัครต่ออายุเป็นรอบผูกพันใหม่อีก $months เดือน แต่จะไม่ยุติรอบปัจจุบัน โดยระบบจะยังเรียกเก็บเงินรายเดือนที่เหลือต่อไปจนครบทั้ง $months งวด';
  }

  @override
  String paywallCommitmentRenewalTitle(Object months) {
    return 'หลังจาก $months เดือน';
  }

  @override
  String paywallCommitmentRenewalBody(Object months) {
    return 'การสมัครจะต่ออายุเป็นรอบผูกพันใหม่อีก $months เดือน เว้นแต่คุณจะยกเลิกก่อนวันที่ต่ออายุ';
  }

  @override
  String get monthlyCommitment => 'ค่าใช้จ่ายประจำต่อเดือน';

  @override
  String get monthlyIncome => 'รายรับรายเดือน';

  @override
  String get activeBills => 'บิลที่ใช้งานอยู่';

  @override
  String get activePaychecks => 'รายการเงินเดือนที่ใช้งานอยู่';

  @override
  String get dueIn7Days => 'ครบกำหนดภายใน 7 วัน';

  @override
  String get dueThisMonth => 'ครบกำหนดเดือนนี้';

  @override
  String get dueLater => 'ครบกำหนดภายหลัง';

  @override
  String get activeSchedules => 'กำหนดการที่ใช้งานอยู่';

  @override
  String get paymentHistoryAndUpcoming => 'ประวัติและรายการชำระเงินที่กำลังจะถึง';

  @override
  String get confirmPayment => 'ยืนยัน';

  @override
  String get nextPaymentDue => 'การชำระเงินครั้งถัดไป';

  @override
  String paidStatusOn(Object date) {
    return 'ชำระแล้วเมื่อ $date';
  }

  @override
  String get dueTodayStatus => 'ครบกำหนดวันนี้';

  @override
  String get dueTomorrowStatus => 'ครบกำหนดพรุ่งนี้';

  @override
  String dueInDaysStatus(Object days) {
    return 'ครบกำหนดในอีก $days วัน';
  }

  @override
  String overdueByDaysStatus(Object days) {
    return 'เกินกำหนด $days วัน';
  }

  @override
  String get paid => 'ชำระแล้ว';

  @override
  String get recurringOccurrenceScheduledDate => 'วันที่กำหนดไว้';

  @override
  String showOlderPayments(Object count) {
    return 'แสดงการชำระเงินก่อนหน้า $count รายการ';
  }

  @override
  String get showLess => 'แสดงน้อยลง';

  @override
  String get viewPaymentHistory => 'ดูประวัติการชำระเงิน';

  @override
  String get totalPaid => 'ชำระแล้วทั้งหมด';

  @override
  String get totalCycles => 'จำนวนรอบทั้งหมด';

  @override
  String get perCycle => 'ต่อรอบ';

  @override
  String get nextDue => 'ครบกำหนดครั้งถัดไป';

  @override
  String get totalDeducted => 'ยอดหักทั้งหมด';

  @override
  String get confirmRemainingCycles => 'ยืนยันรอบที่เหลือหรือไม่';

  @override
  String confirmRemainingSubtitle(Object count) {
    return 'คุณมีการชำระเงินที่ผ่านมาอีก $count รายการที่ยังไม่ได้ยืนยัน ต้องการยืนยันโดยใช้การตั้งค่าเริ่มต้นหรือไม่';
  }

  @override
  String confirmAllPayments(Object count) {
    return 'ยืนยันการชำระเงินทั้ง $count รายการ';
  }

  @override
  String get unconfirmedPastCycles => 'รอบที่ผ่านมาแต่ยังไม่ยืนยัน';

  @override
  String get chaseSapphire => 'บัตรเครดิต KBank Platinum';

  @override
  String get highYieldSavings => 'บัญชีออมทรัพย์ดอกเบี้ยสูง';

  @override
  String get monekoPreview => 'ตัวอย่าง Moneko';

  @override
  String get sarahCollins => 'พิมพ์ชนก ศรีสุข';

  @override
  String get switchToMonthlyView => 'เปลี่ยนเป็นมุมมองรายเดือน';

  @override
  String get switchToDailyView => 'เปลี่ยนเป็นมุมมองรายวัน';

  @override
  String get total => 'ยอดรวม';

  @override
  String get monthlySpend => 'ค่าใช้จ่ายรายเดือน';

  @override
  String get noWallet => 'ไม่มีกระเป๋าเงิน';

  @override
  String get excludeFromWalletAnalytics => 'ไม่นับรวมในการวิเคราะห์กระเป๋าเงิน';

  @override
  String get excludeFromWalletAnalyticsDescription => 'แสดงกระเป๋าเงินนี้ไว้โดยไม่นับรวมในยอดรวมของกระเป๋าเงิน';

  @override
  String get excludeFromWalletAnalyticsDetails => 'ไม่นับกระเป๋าเงินนี้รวมในมูลค่าสุทธิทั้งหมด ข้อมูลสรุป และกราฟ ข้อมูลของคุณยังคงปลอดภัยและแสดงอยู่ในการ์ดกระเป๋าเงิน';

  @override
  String get excludedFromAnalytics => 'ไม่นับรวมในการวิเคราะห์';

  @override
  String get reports => 'รายงาน';

  @override
  String get monthlyReportPreviousPeriod => 'ช่วงก่อนหน้า';

  @override
  String get monthlyReportNextPeriod => 'ช่วงถัดไป';

  @override
  String get monthlyReportSelectPeriod => 'เลือกช่วงเวลาของรายงาน';

  @override
  String get currentPeriod => 'ช่วงเวลาปัจจุบัน';

  @override
  String get completedPeriod => 'ช่วงเวลาที่สิ้นสุดแล้ว';

  @override
  String get returnToCurrentPeriod => 'กลับไปยังช่วงเวลาปัจจุบัน';

  @override
  String get closingBalance => 'ยอดคงเหลือปลายงวด';

  @override
  String get monthlyReportCompletedSafeSpendUnavailable => 'ยอดที่ใช้จ่ายได้อย่างปลอดภัยใช้ได้เฉพาะช่วงเวลาปัจจุบันเท่านั้น';

  @override
  String get monthlyReportCompletedRecurringUnavailable => 'กำหนดการของรายการประจำแสดงภาระผูกพันปัจจุบัน จึงไม่รวมอยู่ในรายงานของช่วงเวลาที่สิ้นสุดแล้ว';

  @override
  String monthlyReportCompletedSummary(Object closingBalance, Object currencyCode, Object netCashFlow, Object status) {
    return 'ช่วงเวลานี้สิ้นสุดด้วยสถานะ $status โดยมีกระแสเงินสดสุทธิ $netCashFlow $currencyCode และยอดคงเหลือปลายงวด $closingBalance $currencyCode';
  }

  @override
  String get importNotRecurringAction => 'ไม่ใช่รายการประจำใช่ไหม';

  @override
  String get importReleaseSeriesTitle => 'นำเข้าเป็นรายการแยกกันหรือไม่';

  @override
  String importReleaseSeriesDescription(Object count) {
    return 'Moneko ตรวจพบรายการ $count รายการนี้เป็นชุดรายการประจำ เมื่อแยกรายการแล้ว แต่ละรายการจะถูกนำเข้าเป็นรายการแยก';
  }

  @override
  String importReleaseSeriesOverview(Object count) {
    return 'รายการในชุดนี้ ($count)';
  }

  @override
  String get importReleaseSeriesConfirm => 'แยกรายการ';

  @override
  String importSeriesTransactionCount(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count รายการ',
      one: '1 รายการ',
    );
    return '$_temp0';
  }

  @override
  String get paywallCommitmentBilledMonthlyShort => 'เรียกเก็บเงินรายเดือน';

  @override
  String get paywallCancelAnytime => 'ยกเลิกได้ทุกเมื่อ';

  @override
  String paywallBadgeSavePercent(Object percent) {
    return 'ประหยัด $percent%';
  }

  @override
  String get aiMappings => 'การจับคู่ด้วย AI';

  @override
  String remapTitle(Object fromLabel, Object toLabel) {
    return '$fromLabel → $toLabel';
  }

  @override
  String get editMapping => 'แก้ไขการจับคู่';

  @override
  String get addMapping => 'เพิ่มการจับคู่';

  @override
  String get logExpenseWithSiri => 'บันทึกรายจ่ายด้วย Siri';

  @override
  String get siriNoSetupRequired => 'ไม่ต้องตั้งค่าล่วงหน้า ใช้ Siri ได้ทันที';

  @override
  String paywallCommitmentAgreementTerms(Object months, Object price) {
    return 'ฉันยอมรับการชำระเงินรายเดือนจำนวน $months งวด งวดละ $price การยกเลิกจะป้องกันเฉพาะการเริ่มข้อผูกมัดรอบถัดไป ส่วนยอดที่เหลือของรอบปัจจุบันยังคงถูกเรียกเก็บ';
  }

  @override
  String monthlyPayments(Object months) {
    return 'ชำระรายเดือน $months งวด';
  }

  @override
  String get monthlyRate => 'ราคารายเดือน';

  @override
  String pricePerMo(Object price) {
    return '$price / เดือน';
  }

  @override
  String get duration => 'ระยะเวลา';

  @override
  String monthsCount(Object count) {
    return '$count เดือน';
  }

  @override
  String get transactionsAssignedToPocket => 'รายการที่กำหนดให้กระเป๋าย่อย';

  @override
  String get bankConnections => 'การเชื่อมต่อธนาคาร';

  @override
  String get connected => 'เชื่อมต่อแล้ว';

  @override
  String get bankConnectionDisconnecting => 'กำลังยกเลิกการเชื่อมต่อ';

  @override
  String get bankConnectionRemoved => 'นำออกแล้ว';

  @override
  String get bankConnectionNotAssigned => 'ยังไม่ได้กำหนดให้กระเป๋าเงิน';

  @override
  String get bankConnectionFinishSetup => 'ตั้งค่าให้เสร็จ';

  @override
  String get bankConnectionReconnect => 'เชื่อมต่ออีกครั้ง';

  @override
  String bankConnectionWalletCount(Object count) {
    return 'กระเป๋าเงินที่เชื่อมโยง $count รายการ';
  }

  @override
  String get manageMembershipTitle => 'จัดการการสมัครสมาชิก';

  @override
  String get manageMembershipViewStatus => 'ดูสถานะการสมัครสมาชิก';

  @override
  String get manageMembershipViewStatusDescription => 'ดูแพ็กเกจปัจจุบัน วันที่ต่ออายุ และรายละเอียดการเรียกเก็บเงิน';

  @override
  String get manageMembershipCancelPlan => 'ยกเลิกแพ็กเกจ';

  @override
  String get manageMembershipCancelPlanDescription => 'ยกเลิกแพ็กเกจและหยุดการต่ออายุในอนาคต';

  @override
  String get cancelReasonTitle => 'ทำไมคุณถึงต้องการยกเลิก?';

  @override
  String get cancelReasonSubtitle => 'ช่วยเราปรับปรุง Moneko คำตอบของคุณจะไม่ส่งผลต่อการยกเลิก';

  @override
  String get cancelReasonTooExpensive => 'ราคาแพงเกินไป';

  @override
  String get cancelReasonFoundAlternative => 'พบทางเลือกอื่น';

  @override
  String get cancelReasonNotUsingEnough => 'ใช้งานไม่บ่อย';

  @override
  String get cancelReasonAppIssue => 'ปัญหาเกี่ยวกับแอป';

  @override
  String get cancelReasonAppIssuePlaceholder => 'อธิบายปัญหาที่คุณพบ';

  @override
  String get cancelReasonMissingSpecificFeature => 'ขาดฟีเจอร์ที่ต้องการ';

  @override
  String get cancelReasonMissingSpecificFeaturePlaceholder => 'คุณกำลังมองหาฟีเจอร์อะไร?';

  @override
  String get cancelReasonOther => 'อื่น ๆ';

  @override
  String get cancelReasonOtherPlaceholder => 'บอกรายละเอียดเพิ่มเติม';

  @override
  String get cancelReasonContinue => 'ดำเนินการยกเลิกต่อ';

  @override
  String get editPayment => 'แก้ไขการชำระเงิน';

  @override
  String get recurringOccurrenceEnterAmount => 'กรอกจำนวนเงินที่มากกว่า 0';

  @override
  String get recurringOccurrenceNotAvailable => 'ยังไม่สามารถยืนยันการชำระเงินนี้ได้';

  @override
  String get recurringOccurrenceUnableToLoadWallets => 'ไม่สามารถโหลดกระเป๋าเงินได้';

  @override
  String get recurringOccurrenceWalletsLoading => 'กระเป๋าเงินยังโหลดไม่เสร็จ';

  @override
  String get recurringOccurrenceChooseWalletInCurrency => 'เลือกกระเป๋าเงินที่ใช้สกุลเงินนี้';

  @override
  String get recurringOccurrencePaidDateAfterToday => 'วันที่ชำระเงินต้องไม่เกินวันนี้';

  @override
  String get recurringOccurrenceSignInToConfirm => 'ลงชื่อเข้าใช้เพื่อยืนยันการชำระเงินนี้';

  @override
  String get recurringOccurrenceUnableToUpdate => 'ไม่สามารถอัปเดตการชำระเงินได้';

  @override
  String get recurringOccurrenceUnableToConfirm => 'ไม่สามารถยืนยันการชำระเงินได้';

  @override
  String get recurringOccurrenceUpdateSaved => 'บันทึกการแก้ไขการชำระเงินแล้ว';

  @override
  String get recurringOccurrenceConfirmationSaved => 'บันทึกการยืนยันการชำระเงินแล้ว';

  @override
  String get recurringOccurrenceUnconfirmQuestion => 'ยกเลิกการยืนยันการชำระเงินหรือไม่';

  @override
  String get recurringOccurrenceUnconfirmDescription => 'รายการชำระเงินจะถูกลบ และรายการชำระเงินตามกำหนดจะถูกกู้คืน';

  @override
  String get recurringOccurrenceUnconfirm => 'ยกเลิกการยืนยัน';

  @override
  String get recurringOccurrenceUnableToUnconfirm => 'ไม่สามารถยกเลิกการยืนยันการชำระเงินได้';

  @override
  String get recurringOccurrenceUnconfirmed => 'ยกเลิกการยืนยันการชำระเงินแล้ว';

  @override
  String get recurringOccurrenceWalletsUnavailable => 'ไม่มีกระเป๋าเงินที่พร้อมใช้งาน';

  @override
  String get recurringOccurrenceLoadingWallets => 'กำลังโหลดกระเป๋าเงิน...';

  @override
  String get recurringOccurrenceChooseWallet => 'เลือกกระเป๋าเงิน';

  @override
  String get recurringOccurrenceDateReceived => 'วันที่ได้รับ';

  @override
  String get recurringOccurrenceDatePaid => 'วันที่ชำระ';

  @override
  String get recurringOccurrenceActualAmount => 'จำนวนเงินจริง';

  @override
  String get recurringOccurrenceSettlementLocked => 'การชำระเงินนี้มีรายการที่เกี่ยวข้องกับการชำระยอดแล้ว แก้ไขได้เฉพาะโน้ตเท่านั้น';

  @override
  String get recurringOccurrenceUpdateFutureAmount => 'อัปเดตจำนวนเงินเริ่มต้นสำหรับการชำระเงินครั้งถัดไป';

  @override
  String get recurringOccurrenceConfirming => 'กำลังยืนยัน...';

  @override
  String get recurringOccurrenceUnconfirmPayment => 'ยกเลิกการยืนยันการชำระเงิน';

  @override
  String get signInToConfirmPayments => 'ลงชื่อเข้าใช้เพื่อยืนยันการชำระเงิน';

  @override
  String get chooseAWalletForConfirmation => 'เลือกกระเป๋าเงินสำหรับยืนยันการชำระเงิน';

  @override
  String get unableToConfirmRemainingPayments => 'ไม่สามารถยืนยันการชำระเงินที่ผ่านมาที่เหลือได้';

  @override
  String successfullyConfirmedPastPayments(Object count) {
    return 'ยืนยันการชำระเงินที่ผ่านมาแล้ว $count รายการ';
  }

  @override
  String get depositWithdrawWallet => 'ฝาก/ถอนเงิน';

  @override
  String get walletCreatedSuccessfully => 'สร้างกระเป๋าเงินสำเร็จแล้ว';

  @override
  String get walletUpdatedSuccessfully => 'อัปเดตกระเป๋าเงินสำเร็จแล้ว';

  @override
  String get transferCompletedSuccessfully => 'โอนเงินสำเร็จแล้ว';

  @override
  String get transferUpdatedSuccessfully => 'อัปเดตการโอนเงินสำเร็จแล้ว';

  @override
  String get transferDeletedSuccessfully => 'ลบการโอนเงินสำเร็จแล้ว';

  @override
  String activePaycheckCount(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'เงินเดือนที่ใช้งานอยู่ $count รายการ',
      one: 'เงินเดือนที่ใช้งานอยู่ 1 รายการ',
    );
    return '$_temp0';
  }

  @override
  String activeBillCount(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'บิลที่ใช้งานอยู่ $count รายการ',
      one: 'บิลที่ใช้งานอยู่ 1 รายการ',
    );
    return '$_temp0';
  }

  @override
  String get importedPayment => 'รายการชำระเงินที่นำเข้า';

  @override
  String get skipped => 'ข้ามแล้ว';

  @override
  String get unableToSkipOccurrence => 'ไม่สามารถข้ามการชำระเงินนี้ได้';

  @override
  String get equal => 'เท่ากัน';

  @override
  String get unsavedChanges => 'การเปลี่ยนแปลงที่ยังไม่ได้บันทึก';

  @override
  String get leaveWithoutSavingChanges => 'ออกโดยไม่บันทึกการเปลี่ยนแปลงหรือไม่?';

  @override
  String get leave => 'ออก';

  @override
  String get replaceReceiptPhoto => 'เปลี่ยนรูปใบเสร็จ';

  @override
  String expiresInDays(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count วัน',
      one: '1 วัน',
    );
    return 'หมดอายุในอีก $_temp0';
  }

  @override
  String expiresInHours(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ชั่วโมง',
      one: '1 ชั่วโมง',
    );
    return 'หมดอายุในอีก $_temp0';
  }

  @override
  String expiredDaysAgo(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count วัน',
      one: '1 วัน',
    );
    return 'หมดอายุเมื่อ $_temp0 ที่แล้ว';
  }

  @override
  String get noInternetWhilePayingWithApplePay => 'ไม่มีอินเทอร์เน็ตขณะชำระเงินด้วย Apple Pay?';

  @override
  String get applePayOfflineSyncDescription => 'ไม่ต้องกังวล Moneko จะบันทึกรายการไว้บน iPhone ของคุณ และซิงค์ให้อัตโนมัติในครั้งถัดไปที่คุณเปิดแอปขณะเชื่อมต่ออินเทอร์เน็ต';

  @override
  String dayOfTotal(Object current, Object total) {
    return 'วันที่ $current จาก $total';
  }

  @override
  String get aiProgressGettingThingsReady => 'กำลังเตรียม...';

  @override
  String get aiProgressReadingTheDetails => 'กำลังอ่านรายละเอียด...';

  @override
  String get aiProgressLookingThroughReceipt => 'กำลังตรวจสอบใบเสร็จของคุณ...';

  @override
  String get aiProgressReviewingTransactions => 'กำลังตรวจสอบรายการ...';

  @override
  String get aiProgressFinishingUp => 'กำลังดำเนินการขั้นสุดท้าย...';

  @override
  String get aiProgressWorkingOnIt => 'กำลังดำเนินการ...';

  @override
  String get aiProcessingPdfDocument => 'กำลังประมวลผลเอกสาร PDF...';

  @override
  String get aiReadingWhatYouTyped => 'กำลังอ่านข้อความที่คุณพิมพ์...';

  @override
  String get aiLookingThroughYourImage => 'กำลังตรวจสอบรูปภาพของคุณ...';

  @override
  String get aiListeningToYourRecording => 'กำลังฟังเสียงบันทึกของคุณ...';

  @override
  String get aiProcessingFile => 'กำลังประมวลผลไฟล์...';

  @override
  String get aiProcessingLargeFile => 'กำลังประมวลผลไฟล์ขนาดใหญ่...';

  @override
  String get aiExtractingTransactionsFromPdf => 'กำลังดึงข้อมูลรายการจาก PDF...';

  @override
  String get aiFileTooLargeToAnalyze => 'ไฟล์มีขนาดใหญ่เกินกว่าจะวิเคราะห์ได้ กรุณาใช้ไฟล์ที่มีขนาดไม่เกิน 20MB หรือแบ่งเป็นไฟล์ขนาดเล็กลง';

  @override
  String get whereDidYouHearAboutUs => 'คุณรู้จักเราจากช่องทางใด?';

  @override
  String get heardAboutSubtitle => 'เลือกตัวเลือกที่ตรงที่สุด หากรู้จักเราจากช่องทางอื่น ให้เลือก อื่นๆ';

  @override
  String get tellUsWhere => 'โปรดระบุช่องทาง';

  @override
  String get importAndContinue => 'นำเข้าและดำเนินการต่อ';

  @override
  String get areYouCurrentlyUsingOtherApp => 'ตอนนี้คุณกำลังใช้แอปอื่นอยู่หรือไม่?';

  @override
  String get pickYourSourceSubtitle => 'เลือกแหล่งข้อมูลเพื่อดูว่าต้องอัปโหลดไฟล์ใด จากนั้นเราจะนำเข้าไฟล์ไปยังบัญชีส่วนตัวของคุณในขั้นตอนถัดไป';

  @override
  String get friendOrFamily => 'เพื่อนหรือครอบครัว';

  @override
  String get comparePlans => 'เปรียบเทียบแพ็กเกจ';

  @override
  String get spendByYou => 'ค่าใช้จ่ายของคุณในพื้นที่นี้';

  @override
  String get importReviewCompleteTitle => 'นำเข้าเรียบร้อยแล้ว';

  @override
  String get importReviewClosePage => 'ปิดหน้านี้';

  @override
  String get importReviewResultsTitle => 'ผลการนำเข้า';

  @override
  String get importReviewTransactionLogged => 'บันทึกรายการแล้ว';

  @override
  String get importReviewSourceTitle => 'นำเข้าจากข้อมูลที่ส่งต่อ';

  @override
  String get pocketsAiSuggestionsUnavailable => 'ตอนนี้ยังสร้างคำแนะนำไม่ได้ โปรดลองอีกครั้ง';

  @override
  String get plusLockedAiMonthlyBudgetSuggestions => 'คำแนะนำจาก AI สำหรับงบประมาณรายเดือนของแต่ละกระเป๋า';

  @override
  String buildMyMonthPlan(Object month) {
    return 'สร้างแผน $month ของฉัน';
  }

  @override
  String get setUpManually => 'ตั้งค่าด้วยตัวเอง';

  @override
  String helloMonth(Object month) {
    return 'สวัสดี $month';
  }

  @override
  String get aFreshMonthStartsHere => 'เริ่มต้นเดือนใหม่ได้จากตรงนี้';

  @override
  String planForMonth(Object month) {
    return 'แผนสำหรับ $month';
  }

  @override
  String get personalizingYourPlan => 'กำลังปรับแผนให้เหมาะกับคุณ...';

  @override
  String get pocketsAiPageLoadingBody => 'Moneko AI กำลังวิเคราะห์การใช้จ่ายที่ผ่านมา เพื่อกำหนดเป้าหมายงบประมาณแต่ละกระเป๋าให้เหมาะกับคุณ';

  @override
  String get reviewingPastSpending => 'กำลังดูการใช้จ่ายที่ผ่านมา...';

  @override
  String get analyzingRecurringCommitments => 'กำลังวิเคราะห์ค่าใช้จ่ายประจำ...';

  @override
  String get balancingPocketTargets => 'กำลังปรับสมดุลเป้าหมายงบประมาณ...';

  @override
  String get finalizingYourPlan => 'กำลังจัดแผนของคุณให้เรียบร้อย...';

  @override
  String get totalAvailableThisMonth => 'ยอดรวมที่ใช้ได้ในเดือนนี้';

  @override
  String get planForThisMonth => 'แผนสำหรับเดือนนี้';

  @override
  String get carriedFromLastMonth => 'ยกมาจากเดือนที่แล้ว';

  @override
  String get toCoverFromLastMonth => 'ยอดจากเดือนที่แล้วที่ต้องชดเชย';

  @override
  String get whatYouDidWell => 'สิ่งที่คุณทำได้ดี';

  @override
  String get smartSpendingStrategy => 'กลยุทธ์การใช้จ่ายอย่างชาญฉลาด';

  @override
  String get budgetingPeaceOfMind => 'วางแผนงบได้อย่างสบายใจ';

  @override
  String get suggestedPocketTargets => 'เป้าหมายงบประมาณแต่ละกระเป๋าที่แนะนำ';

  @override
  String get pocketsAiPagePocketsSectionSubtitle => 'ปรับตามการใช้จ่ายที่ผ่านมาและสัดส่วนงบประมาณที่เหมาะสม';

  @override
  String get aiBudgetPlanAppliedSuccessfully => 'ใช้แผนงบประมาณจาก AI เรียบร้อยแล้ว!';

  @override
  String get lastMonthSpent => 'ใช้ไปเมื่อเดือนที่แล้ว';

  @override
  String get thisMonthSoFar => 'เดือนนี้จนถึงตอนนี้';

  @override
  String get addThisMonth => 'เพิ่มในเดือนนี้';

  @override
  String get carriedIn => 'ยอดยกมา';

  @override
  String get availableAfterPlan => 'คงเหลือหลังวางแผน';

  @override
  String get planned => 'วางแผนแล้ว';

  @override
  String get viewMore => 'ดูเพิ่มเติม';

  @override
  String get howThisPlanWasMade => 'แผนนี้คำนวณมาอย่างไร';

  @override
  String get whyThisTargetFits => 'ทำไมเป้าหมายนี้จึงเหมาะกับคุณ';

  @override
  String get pocketsAiPageDisclaimer => 'ทั้งหมดนี้เป็นเพียงคำแนะนำ คุณเป็นผู้ตัดสินใจเสมอ และสามารถปรับ เพิ่ม หรือลดงบในแต่ละกระเป๋าได้ทุกเมื่อ';

  @override
  String get win => 'ความสำเร็จ';

  @override
  String get strategy => 'กลยุทธ์';

  @override
  String get mindset => 'แนวคิด';

  @override
  String get covered => 'ครอบคลุมแล้ว';

  @override
  String get aiBlueprint => 'แผนจาก AI';

  @override
  String get welcome => 'ยินดีต้อนรับ';

  @override
  String get freshStart => 'การเริ่มต้นใหม่';

  @override
  String get progress => 'ความคืบหน้า';

  @override
  String get upcoming => 'กำลังจะมาถึง';

  @override
  String get milestone => 'หมุดหมายสำคัญ';

  @override
  String helloMonthName(Object month) {
    return 'สวัสดี $month ✨';
  }

  @override
  String startingMonthWithExtra(Object amount, Object month) {
    return 'คุณเริ่ม $month พร้อมเงินเพิ่มอีก $amount';
  }

  @override
  String introRolloverDescription(Object month) {
    return 'งบที่ไม่ได้ใช้จาก $month ถูกยกมาแล้ว มาดูกันว่าควรนำไปใช้ตรงไหนให้เกิดประโยชน์ที่สุด';
  }

  @override
  String get carriedForward => 'ยอดยกมา';

  @override
  String get newMonthFreshBalance => 'เดือนใหม่ ยอดใหม่';

  @override
  String introPocketAdjustmentDescription(Object amount, Object month, Object pocket) {
    return 'เดือนที่แล้ว $pocket ใช้เกินแผนไป $amount เราสามารถปรับงบของ $month ให้เข้ากับการใช้จ่ายจริงของคุณได้';
  }

  @override
  String abovePlanInMonth(Object month) {
    return 'เกินแผนใน $month';
  }

  @override
  String youFinishedMonthOnPlan(Object month) {
    return 'คุณจบ $month ได้ตามแผน 🎉';
  }

  @override
  String introOnTrackDescription(Object month) {
    return 'คุณควบคุมค่าใช้จ่ายให้อยู่ในงบรายเดือนได้ มานำสิ่งที่ได้ผลไปใช้วางแผน $month กัน';
  }

  @override
  String onTrackOfTotal(Object onTrack, Object total) {
    return '$onTrack จาก $total';
  }

  @override
  String get pocketsOnBudget => 'กระเป๋างบที่อยู่ในงบ';

  @override
  String get greatProgressLastMonth => 'เดือนที่แล้วคุณมีพัฒนาการที่ดีมาก';

  @override
  String introProgressDescription(Object amount, Object month) {
    return 'คุณใช้จ่ายน้อยกว่าเดือนก่อนหน้า $amount มารักษาจังหวะที่ดีนี้ต่อใน $month กัน';
  }

  @override
  String spentVsMonth(Object month) {
    return 'การใช้จ่ายเทียบกับ $month';
  }

  @override
  String monthIsLookingBusy(Object month) {
    return '$month ดูจะเป็นเดือนที่มีหลายรายการ';
  }

  @override
  String introUpcomingDescription(Object amount) {
    return 'คุณมีรายการจ่ายประจำที่กำลังจะถึงรวม $amount แล้ว มาจัดงบส่วนที่เหลือให้เหมาะกับรายการเหล่านี้กัน';
  }

  @override
  String get scheduledBills => 'บิลที่กำหนดไว้';

  @override
  String yourOrdinalMonthWithMoneko(Object ordinal) {
    return 'เดือนที่ $ordinal ของคุณกับ Moneko';
  }

  @override
  String introMilestoneDescription(Object month) {
    return 'ตอนนี้เรามีประวัติการใช้จ่ายเพียงพอแล้ว จึงปรับแผนของ $month ให้เข้ากับการใช้จ่ายจริงของคุณได้มากขึ้น';
  }

  @override
  String monthsAbbreviation(Object count) {
    return '$count เดือน';
  }

  @override
  String get withMoneko => 'กับ Moneko';

  @override
  String get introFreshStartDescription => 'เดือนใหม่คือจุดเริ่มต้นใหม่ ตั้งแผนของคุณ แล้ว Moneko จะเรียนรู้จากรูปแบบการใช้จ่ายของคุณ';

  @override
  String monthsWithMoneko(Object count) {
    return '$count เดือนกับ Moneko';
  }

  @override
  String get pocketsChangedWhilePreparingPlan => 'กระเป๋างบของคุณมีการเปลี่ยนแปลงระหว่างที่กำลังเตรียมแผน โปรดลองอีกครั้ง';

  @override
  String workingForElapsed(Object elapsed) {
    return 'กำลังประมวลผลมาแล้ว $elapsed';
  }

  @override
  String get merchantWebsite => 'เว็บไซต์ร้านค้า';

  @override
  String get addMerchantWebsite => 'เพิ่มเว็บไซต์ร้านค้า';

  @override
  String get browse => 'สำรวจ';

  @override
  String get captureAndIntegrations => 'การบันทึกและการเชื่อมต่อ';

  @override
  String get healthReport => 'สุขภาพการเงิน';

  @override
  String recurrenceDaysUnit(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'วัน',
    );
    return '$_temp0';
  }

  @override
  String recurrenceWeeksUnit(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'สัปดาห์',
    );
    return '$_temp0';
  }

  @override
  String recurrenceMonthsUnit(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'เดือน',
    );
    return '$_temp0';
  }

  @override
  String recurrenceYearsUnit(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ปี',
    );
    return '$_temp0';
  }

  @override
  String get chooseMerchant => 'เลือกร้านค้า';

  @override
  String get transactionAlreadySaved => 'ไม่บังคับ ธุรกรรมของคุณบันทึกไว้แล้ว';

  @override
  String get unableToSearchMerchants => 'ไม่สามารถค้นหาร้านค้าได้ โปรดลองอีกครั้ง';

  @override
  String get unableToSaveMerchant => 'ไม่สามารถบันทึกร้านค้านี้ได้ โปรดลองอีกครั้ง';

  @override
  String get results => 'ผลลัพธ์';

  @override
  String get useCustomName => 'ใช้ชื่อที่กำหนดเอง';

  @override
  String selectMerchant(Object name) {
    return 'เลือก $name';
  }

  @override
  String get searchByNameOrDomain => 'ค้นหาด้วยชื่อหรือโดเมน';

  @override
  String get keepCustomTextEntry => 'ใช้ข้อความค้นหาเป็นข้อความที่กำหนดเอง';

  @override
  String get searchMerchantIdentity => 'ค้นหาข้อมูลร้านค้า';

  @override
  String get merchantIdentityDescription => 'พิมพ์ชื่อร้านค้าหรือโดเมนเพื่อค้นหาโลโก้อย่างเป็นทางการโดยอัตโนมัติ';

  @override
  String get selectTransactionsToUpdate => 'เลือกธุรกรรมที่จะอัปเดต';

  @override
  String updateTransactions(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'อัปเดต $count ธุรกรรม',
      one: 'อัปเดต 1 ธุรกรรม',
    );
    return '$_temp0';
  }

  @override
  String get applyMerchant => 'กำหนดร้านค้า';

  @override
  String get verifiedMerchant => 'ร้านค้าที่ผ่านการยืนยัน';

  @override
  String get customMerchantText => 'ข้อความร้านค้าแบบกำหนดเอง';

  @override
  String transactionDate(Object day, Object month, Object year) {
    return '$month $day, $year';
  }

  @override
  String get noOtherTransactionsFound => 'ไม่พบธุรกรรมอื่น';

  @override
  String get noMatchingTransactionsForMerchant => 'ไม่มีธุรกรรมที่ตรงกันในสกุลเงินนี้ให้กำหนดร้านค้าใหม่';

  @override
  String get applyMerchantToOtherTransactions => 'กำหนดร้านค้านี้ให้กับธุรกรรมอื่นด้วยหรือไม่?';

  @override
  String get chooseTransactionsForMerchant => 'เลือกธุรกรรมอื่นในพื้นที่นี้ที่ต้องการกำหนดร้านค้านี้ให้';

  @override
  String get loadingSavedSplit => 'กำลังโหลดการแบ่งที่บันทึกไว้';

  @override
  String get whatsappIsTemporarilyUnavailable => 'WhatsApp ไม่พร้อมใช้งานชั่วคราว';

  @override
  String get whatsappUnavailableUseTelegram => 'WhatsApp ไม่พร้อมใช้งานชั่วคราว ในระหว่างนี้ โปรดใช้ Telegram เพื่อเชื่อมต่อกับ Moneko';

  @override
  String get useTelegram => 'ใช้ Telegram';

  @override
  String get siriLogExpensePrompt => 'คุณใช้จ่ายอะไรไปบ้าง? คุณสามารถระบุสกุลเงิน ร้านค้า วันที่ เวลา Space และกระเป๋าเงินได้';

  @override
  String get siriLogIncomePrompt => 'คุณได้รับรายรับอะไร? คุณสามารถระบุสกุลเงิน แหล่งที่มา วันที่ เวลา Space และกระเป๋าเงินได้';

  @override
  String get siriLogExpenseDescription => 'บอกจำนวนเงิน สกุลเงิน ร้านค้า วันที่ เวลา Space และกระเป๋าเงินในประโยคเดียว';

  @override
  String get siriLogIncomeDescription => 'บอกจำนวนเงิน สกุลเงิน แหล่งที่มา วันที่ เวลา Space และกระเป๋าเงินในประโยคเดียว';

  @override
  String get spendingDailyNoComparison => 'ไม่มีข้อมูลเปรียบเทียบกับเดือนที่แล้ว';

  @override
  String spendingDailyPerDay(Object amount) {
    return '$amount/วัน';
  }

  @override
  String spendingDailyVsLastMonth(Object percent) {
    return '$percent% เทียบกับเดือนที่แล้ว';
  }

  @override
  String get pocketsCopyPreviousPlanTitle => 'คัดลอกแผนก่อนหน้าหรือไม่?';

  @override
  String get pocketsCopyPreviousPlanDescription => 'คัดลอก Pockets และงบประมาณรายเดือนจากการตั้งค่าล่าสุดของคุณ ชื่อ ไอคอน สี หมวดหมู่ และจำนวนงบประมาณของ Pocket จะยังคงเดิม และคุณสามารถแก้ไขทุกอย่างได้ภายหลัง';

  @override
  String get budgetCompanionNoCategories => 'ยังไม่มีข้อมูลการใช้จ่ายตามหมวดหมู่';

  @override
  String budgetCompanionSpentOf(Object amount) {
    return 'ใช้ไปจากทั้งหมด $amount';
  }

  @override
  String budgetCompanionLeft(Object amount) {
    return 'เหลือ $amount';
  }

  @override
  String budgetCompanionOver(Object amount) {
    return 'เกินงบ $amount';
  }

  @override
  String get budgetCompanionHappy => 'ดูดีเลย!';

  @override
  String get budgetCompanionEncouraging => 'เยี่ยม! ยังเป็นไปตามแผน';

  @override
  String get budgetCompanionConcerned => 'ใกล้ถึงงบแล้ว!';

  @override
  String get budgetCompanionOops => 'อุ๊ปส์! เดือนนี้เราใช้เกินงบแล้ว';

  @override
  String get budgetCompanionPlanning => 'มาวางแผนกัน!';

  @override
  String get budgetCompanionNoBudget => 'ยังไม่ได้ตั้งงบประมาณ';

  @override
  String get budgetCompanionSpentThisDay => 'ใช้จ่ายวันนี้';

  @override
  String get budgetCompanionNoComparison => 'ไม่มีช่วงก่อนหน้าให้เปรียบเทียบ';

  @override
  String budgetCompanionLess(Object percent) {
    return 'น้อยกว่าเดือนที่แล้ว $percent%';
  }

  @override
  String budgetCompanionMore(Object percent) {
    return 'มากกว่าเดือนที่แล้ว $percent%';
  }

  @override
  String budgetCompanionLessDay(Object percent) {
    return 'น้อยกว่าวันก่อนหน้า $percent%';
  }

  @override
  String budgetCompanionMoreDay(Object percent) {
    return 'มากกว่าวันก่อนหน้า $percent%';
  }

  @override
  String get budgetCompanionSame => 'ใช้จ่ายเท่ากับเดือนที่แล้ว';

  @override
  String get budgetCompanionSameDay => 'ใช้จ่ายเท่ากับวันก่อนหน้า';

  @override
  String get pocketPlanNeedsReview => 'ตรวจสอบแผน Pocket ที่บันทึกไว้';

  @override
  String get pocketPlanReviewDescription => 'เปรียบเทียบการเปลี่ยนแปลงที่บันทึกไว้กับแผนปัจจุบันก่อนนำไปใช้อีกครั้ง';

  @override
  String get pocketPlanDiscardDescription => 'ลบการเปลี่ยนแปลงที่บันทึกไว้และใช้แผนปัจจุบันจากเซิร์ฟเวอร์ต่อหรือไม่?';

  @override
  String get pocketPlanReapply => 'นำการเปลี่ยนแปลงที่บันทึกไว้มาใช้อีกครั้ง';

  @override
  String get pocketPlanDiscard => 'ลบการเปลี่ยนแปลงที่บันทึกไว้';

  @override
  String get pocketPlanCurrent => 'แผนปัจจุบัน';

  @override
  String get pocketPlanSaved => 'การเปลี่ยนแปลงที่บันทึกไว้';

  @override
  String get emailSenderPending => 'รอการยืนยัน';

  @override
  String get emailSenderVerified => 'ผู้ส่งที่ได้รับอนุญาต';

  @override
  String get emailSenderResend => 'ส่งอีเมลยืนยันอีกครั้ง';

  @override
  String get emailSenderVerificationSent => 'ส่งอีเมลยืนยันแล้ว เปิดลิงก์ในกล่องจดหมายเพื่ออนุญาตผู้ส่งรายนี้';

  @override
  String get emailSenderVerificationComplete => 'ยืนยันผู้ส่งเรียบร้อยและเพิ่มไว้ในรายชื่อผู้ส่งที่อนุญาตแล้ว';

  @override
  String get emailSenderVerifiedOtherAccount => 'ยืนยันผู้ส่งสำหรับบัญชีที่ส่งคำขอแล้ว โปรดเข้าสู่ระบบบัญชีนั้นเพื่อจัดการผู้ส่ง';

  @override
  String get emailSenderVerificationPendingMessage => 'ผู้ส่งรายนี้กำลังรอการยืนยัน ตรวจสอบกล่องจดหมายหรือส่งอีเมลยืนยันอีกครั้ง';

  @override
  String get emailSenderVerificationDescription => 'เราจะส่งลิงก์ยืนยันไปยังอีเมลนี้ ระบบจะนำเข้าใบเสร็จหลังจากเจ้าของกล่องจดหมายอนุญาตบัญชีนี้แล้ว';

  @override
  String get notificationRepairProcessing => 'กำลังตรวจสอบการแจ้งเตือนแบบพุช…';

  @override
  String get emailFileImportAccountEmailAlreadyIncluded => 'อีเมลบัญชี Moneko ของคุณอยู่ในรายชื่อผู้ส่งที่อนุญาตแล้ว ไม่ต้องเพิ่มอีกครั้ง';

  @override
  String get aiClarificationNotSaved => 'รายละเอียดเหล่านี้จะถูกบันทึกเมื่อคุณยืนยัน';

  @override
  String get aiClarificationCustomAnswer => 'พิมพ์คำตอบของคุณเอง';

  @override
  String get aiInputSavedForLater => 'บันทึกข้อมูลไว้ในอุปกรณ์นี้แล้ว การวิเคราะห์จะดำเนินต่อเมื่อคุณเปิด Moneko ขณะเชื่อมต่ออินเทอร์เน็ต';

  @override
  String get unlockMonekoPlus => 'ปลดล็อก Moneko Plus';

  @override
  String get unlimitedAiExpenseCapture => 'บันทึกรายจ่ายด้วย AI ได้ไม่จำกัด';

  @override
  String get unlimitedSpacesWallets => 'Space และกระเป๋าเงินไม่จำกัด';

  @override
  String get multiCurrencyLiveRates => 'รองรับหลายสกุลเงินและอัตราแลกเปลี่ยนแบบเรียลไทม์';

  @override
  String get bankSyncUsCanada => 'ซิงค์ธนาคาร (สหรัฐฯ และแคนาดา)';

  @override
  String get seeAllPlans => 'ดูแพ็กเกจทั้งหมด';

  @override
  String monthlyMonth(Object monthly) {
    return '$monthly/เดือน';
  }

  @override
  String get whatsAppTelegramTracking => 'บันทึกผ่าน WhatsApp และ Telegram';

  @override
  String get moneySmarterWithMonekoPlus => 'จัดการเงินได้ฉลาดยิ่งขึ้นด้วย\nMoneko Plus';

  @override
  String get budgetCompanionSpentByCategory => 'รายจ่ายตามหมวดหมู่';

  @override
  String budgetCompanionHappy1(Object month) {
    return 'สวัสดี $month!';
  }

  @override
  String get budgetCompanionHappy2 => 'ไปได้สวยเลย!';

  @override
  String get budgetCompanionHappy3 => 'เริ่มได้ดีเลย!';

  @override
  String get budgetCompanionHappy4 => 'ยังตามแผนอยู่เลย!';

  @override
  String get budgetCompanionHappy5 => 'กำลังดีเลย!';

  @override
  String get budgetCompanionHappy6 => 'ทำแบบนี้ต่อไปนะ!';

  @override
  String get budgetCompanionHappy7 => 'ยังเหลืออีกเยอะเลย!';

  @override
  String get budgetCompanionHappy8 => 'ทำได้ดีมากเลย!';

  @override
  String get budgetCompanionEncouraging1 => 'มาครึ่งทางแล้ว!';

  @override
  String get budgetCompanionEncouraging2 => 'ไปได้สวยเลย!';

  @override
  String get budgetCompanionEncouraging3 => 'ยังตามแผนอยู่!';

  @override
  String get budgetCompanionEncouraging4 => 'ทำได้แน่นอน!';

  @override
  String get budgetCompanionEncouraging5 => 'กำลังไปได้ดี!';

  @override
  String get budgetCompanionEncouraging6 => 'ใกล้แล้ว!';

  @override
  String get budgetCompanionEncouraging7 => 'ไปได้ดีเลย!';

  @override
  String get budgetCompanionEncouraging8 => 'ไปต่อเลย!';

  @override
  String get budgetCompanionConcerned1 => 'ใกล้ถึงขีดจำกัดแล้ว!';

  @override
  String get budgetCompanionConcerned2 => 'เริ่มใกล้แล้ว!';

  @override
  String get budgetCompanionConcerned3 => 'เหลืออีกนิดเดียว!';

  @override
  String get budgetCompanionConcerned4 => 'เหลืออีกนิดเดียว!';

  @override
  String get budgetCompanionConcerned5 => 'ใกล้ถึงขีดจำกัดแล้ว!';

  @override
  String get budgetCompanionConcerned6 => 'เกือบถึงแล้ว!';

  @override
  String get budgetCompanionConcerned7 => 'ผ่อนลงนิดไหม?';

  @override
  String get budgetCompanionConcerned8 => 'ใกล้มากแล้ว!';

  @override
  String get budgetCompanionOverBudget1 => 'เกินงบนิดหน่อย...';

  @override
  String get budgetCompanionOverBudget2 => 'เกินมานิดหน่อย...';

  @override
  String get budgetCompanionOverBudget3 => 'ลองผ่อนลงนิดนะ!';

  @override
  String get budgetCompanionOverBudget4 => 'เกินขีดจำกัดนิดหน่อย...';

  @override
  String get budgetCompanionOverBudget5 => 'มาปรับกันใหม่ไหม?';

  @override
  String get budgetCompanionOverBudget6 => 'เยอะไปนิดหน่อย...';

  @override
  String get budgetCompanionOverBudget7 => 'ลองดูอีกทีนะ!';

  @override
  String get budgetCompanionOverBudget8 => 'เกินงบแล้วนะ!';

  @override
  String get budgetCompanionPlanning1 => 'มาวางแผนกัน!';

  @override
  String get budgetCompanionPlanning2 => 'พร้อมเริ่มหรือยัง?';

  @override
  String get budgetCompanionPlanning3 => 'เริ่มด้วยการตั้งงบเลย!';

  @override
  String get budgetCompanionPlanning4 => 'ทีละนิดก็มีความหมาย!';

  @override
  String get budgetCompanionPlanning5 => 'เงินไปไหนบ้าง?';

  @override
  String get budgetCompanionPlanning6 => 'เริ่มติดตามวันนี้เลย!';

  @override
  String get budgetCompanionPlanning7 => 'แผนของคุณเริ่มตรงนี้!';

  @override
  String get budgetCompanionPlanning8 => 'ก้าวเล็ก ๆ สู่ผลลัพธ์ใหญ่!';

  @override
  String get typeYourOwnAnswer => 'พิมพ์คำตอบของคุณ';

  @override
  String aiClarificationError(Object error) {
    return '$error\nรายละเอียดเหล่านี้จะถูกบันทึกเมื่อคุณยืนยัน';
  }

  @override
  String senderAccountConfirmation(Object accountEmail) {
    return 'คุณกำลังเพิ่มผู้ส่งรายนี้ในบัญชี Moneko ของคุณ ($accountEmail) เราจะส่งลิงก์ยืนยันไปยังอีเมลของผู้ส่ง ใบเสร็จจะถูกนำเข้าเมื่อคุณยืนยันผู้ส่งแล้วเท่านั้น';
  }

  @override
  String get previouslyForwardedAttachmentNotice => 'หากคุณเคยส่งต่อไฟล์แนบมาแล้ว โปรดส่งไฟล์แนบนั้นอีกครั้งหลังจากอนุมัติและยืนยันผู้ส่งรายนี้ ไฟล์แนบที่ส่งมาก่อนหน้านี้จะไม่ถูกนำเข้าโดยอัตโนมัติ';

  @override
  String get verifyingSender => 'กำลังยืนยันผู้ส่ง...';

  @override
  String get senderVerificationLinkExpired => 'ลิงก์ยืนยันนี้หมดอายุแล้ว โปรดขออีเมลยืนยันฉบับใหม่ใน Moneko';

  @override
  String get invalidSenderVerificationLink => 'ลิงก์ยืนยันนี้ไม่ถูกต้องหรือใช้งานไม่ได้แล้ว โปรดขออีเมลยืนยันฉบับใหม่ใน Moneko';

  @override
  String get senderVerificationFailed => 'เราไม่สามารถยืนยันผู้ส่งรายนี้ได้ โปรดลองเปิดลิงก์ยืนยันอีกครั้ง';

  @override
  String get verificationEmailDeliveryFailed => 'เราไม่สามารถส่งอีเมลยืนยันได้ โปรดตรวจสอบว่าอีเมลของผู้ส่งพิมพ์ถูกต้องแล้วลองอีกครั้ง ผู้ส่งรายนี้ยังไม่ได้รับการอนุมัติ';

  @override
  String get walletStartingBalance => 'ยอดคงเหลือเริ่มต้น';

  @override
  String get walletTargetBalance => 'ยอดเงินเป้าหมาย';

  @override
  String get walletRemainingDebt => 'หนี้คงเหลือ';

  @override
  String get walletDebtPaidOff => 'ชำระหนี้หมดแล้ว';

  @override
  String get walletRepaid => 'ชำระแล้ว';

  @override
  String get walletInitialDebt => 'หนี้เริ่มต้น';

  @override
  String get walletOrderSaveFailed => 'ไม่สามารถบันทึกลำดับกระเป๋าเงินได้ โปรดลองอีกครั้ง';

  @override
  String get aiConsentTitle => 'เลือกวิธีใช้ AI ในแบบของคุณ';

  @override
  String get aiConsentProviderDisclosure => 'Moneko ใช้ Google Gemini ผ่าน Google Cloud Vertex AI เพื่อวิเคราะห์ข้อมูลที่คุณป้อนและช่วยคุณจัดการการเงินด้วย AI';

  @override
  String get aiConsentDataDisclosure => 'เมื่อคุณใช้ฟีเจอร์ AI Moneko จะส่งข้อความ ไฟล์บันทึกเสียงต้นฉบับ รูปภาพ และเอกสารของคุณ รวมถึงการแจ้งเตือนที่คุณอนุญาตให้อ่าน พร้อมข้อมูลทางการเงินและข้อมูลครัวเรือนที่เกี่ยวข้องไปยังผู้ให้บริการรายนี้เพื่อประมวลผล สำหรับรายการจากธนาคารที่ไม่มีหมวดหมู่ จะส่งชื่อร้านค้าหรือบุคคลและคำอธิบายจากธนาคาร โดยข้อมูลที่ส่งอาจมีข้อมูลส่วนบุคคลรวมอยู่ด้วย';

  @override
  String get aiConsentChoiceDisclosure => 'การประมวลผลด้วย AI เป็นทางเลือก แม้ไม่อนุญาต คุณก็ยังบันทึกรายการธุรกรรมด้วยตนเองได้ และธนาคารของคุณจะซิงค์ต่อไปตามปกติ คุณเปลี่ยนตัวเลือกนี้ได้ทุกเมื่อในการตั้งค่า';

  @override
  String get aiConsentAllow => 'อนุญาตให้ประมวลผลด้วย AI';

  @override
  String get aiConsentNotNow => 'ไว้ก่อน';

  @override
  String get aiConsentSaving => 'กำลังบันทึกตัวเลือกของคุณ...';

  @override
  String get aiConsentError => 'ไม่สามารถยืนยันหรือบันทึกตัวเลือกการประมวลผลด้วย AI ของคุณได้ ระบบจะระงับการประมวลผลด้วย AI จนกว่าจะยืนยันตัวเลือกของคุณได้สำเร็จ โปรดลองอีกครั้ง';

  @override
  String get aiConsentPrivacyPolicy => 'อ่านนโยบายความเป็นส่วนตัว';

  @override
  String get aiConsentPrivacyLinkError => 'ไม่สามารถเปิดนโยบายความเป็นส่วนตัวได้ โปรดลองอีกครั้ง';

  @override
  String get homeWidgetSetupStatus => 'แตะเพื่อตั้งค่า';

  @override
  String get homeWidgetSignInStatus => 'เข้าสู่ระบบ Moneko';

  @override
  String get homeWidgetLoadDataStatus => 'เปิด Moneko เพื่อโหลดข้อมูลของคุณ';

  @override
  String homeWidgetRemainingAmount(Object amount) {
    return 'คงเหลือ $amount';
  }

  @override
  String get homeWidgetMonthLabel => 'เดือนนี้';

  @override
  String get homeWidgetCachedStatus => 'ข้อมูลที่บันทึกไว้ · เปิดแอปเพื่ออัปเดต';

  @override
  String dashboardBudgetRemainingPeriodLabel(Object period) {
    return '$period · คงเหลือ';
  }

  @override
  String dashboardBudgetOverPeriodLabel(Object period) {
    return '$period · เกินงบ';
  }

  @override
  String dashboardBudgetSpentPeriodLabel(Object period) {
    return '$period · ใช้ไปแล้ว';
  }

  @override
  String dashboardBudgetSpentAndLimit(Object budget, Object spent) {
    return 'ใช้ไป $spent | งบ $budget';
  }

  @override
  String dashboardBudgetSpentAmount(Object amount) {
    return 'ใช้ไปแล้ว $amount';
  }

  @override
  String get aiBackgroundLoadingTitle => 'Moneko กำลังจัดการให้';

  @override
  String get aiBackgroundSuccessTitle => 'เรียบร้อยแล้ว!';

  @override
  String get aiBackgroundErrorTitle => 'ยังทำไม่สำเร็จ';

  @override
  String get aiBackgroundConfirmationTitle => 'ขอถามนิดหนึ่ง';

  @override
  String get aiBackgroundError => 'ทำรายการนี้ไม่สำเร็จ ลองอีกครั้งหรือยกเลิกได้ใน Moneko';

  @override
  String get aiBackgroundStop => 'หยุด';

  @override
  String get aiBackgroundReview => 'ตรวจดูได้ใน Moneko แล้ว';

  @override
  String get aiBackgroundNeedsInput => 'เปิด Moneko เพื่อตอบและทำให้เสร็จ';

  @override
  String get aiBackgroundQueued => 'บันทึกไว้ใน Moneko แล้ว';

  @override
  String get aiBackgroundPaused => 'หยุดไว้ชั่วคราว เปิด Moneko เพื่อทำต่อ';

  @override
  String get notificationChannelReminders => 'การเตือนและสเปซ';

  @override
  String get notificationChannelTransactions => 'รายการที่บันทึกแล้ว';

  @override
  String get notificationChannelWhileOpen => 'ขณะเปิด Moneko อยู่';

  @override
  String get aiBackgroundChannel => 'การวิเคราะห์รายจ่าย';

  @override
  String get aiBackgroundAttentionChannel => 'การแจ้งเตือนการวิเคราะห์รายจ่าย';

  @override
  String get createNewInviteLink => 'สร้างลิงก์ใหม่';

  @override
  String get inviteByEmail => 'เชิญทางอีเมล';

  @override
  String get inviteMembersDescription => 'แชร์ลิงก์หรือส่งคำเชิญทางอีเมล';

  @override
  String get savedInviteLinks => 'ลิงก์ที่ใช้ได้';

  @override
  String get noAvailableInviteLinks => 'ยังไม่มีลิงก์ที่ใช้งานได้';

  @override
  String get shareGroupLink => 'แชร์ลิงก์กลุ่ม';

  @override
  String get createGroupLink => 'สร้างลิงก์กลุ่ม';

  @override
  String get groupInviteLink => 'ลิงก์เชิญเข้ากลุ่ม';

  @override
  String get groupInviteLinkDescription => 'ทุกคนที่มีลิงก์นี้สามารถเข้าร่วมพื้นที่นี้ได้';

  @override
  String get inviteIndividual => 'เชิญทีละคน';

  @override
  String get invitedUserRole => 'เข้าร่วมในฐานะ';

  @override
  String get invitationRoleHelp => 'ผู้ดูแลสามารถเพิ่มรายจ่าย ดูยอดคงเหลือ และจัดการการตั้งค่าและสมาชิกของพื้นที่ได้\n\nสมาชิกสามารถเพิ่มรายจ่ายและดูยอดคงเหลือได้เท่านั้น';

  @override
  String get inviteNeverExpires => 'ไม่มีวันหมดอายุ';

  @override
  String get shareInviteLink => 'แชร์ลิงก์';

  @override
  String get slideToCancel => 'เลื่อนเพื่อยกเลิก';

  @override
  String get invitationReviewTitle => 'คุณได้รับคำเชิญ!';

  @override
  String invitationJoinAsRole(Object role) {
    return 'คุณจะเข้าร่วมในบทบาท $role';
  }

  @override
  String get microphoneOffTitle => 'ไมโครโฟนปิดอยู่';

  @override
  String get microphoneOffDescription => 'เปิดสิทธิ์ใช้ไมโครโฟนให้ Moneko ในการตั้งค่า เพื่อบันทึกรายจ่ายด้วยเสียง หรือจะพิมพ์เองเมื่อไรก็ได้';

  @override
  String get openSettingsAction => 'เปิดการตั้งค่า';

  @override
  String get microphoneReadyHoldToRecord => 'ไมโครโฟนพร้อมแล้ว กดค้างไว้เพื่อบันทึกเสียง';

  @override
  String get rememberCategoryTitle => 'จำหมวดหมู่นี้ไว้ไหม?';

  @override
  String rememberCategoryBody(String category, String label) {
    return 'ต่อไป \"$label\" จะถูกบันทึกในหมวดหมู่ \"$category\"';
  }

  @override
  String get rememberedCategoriesTitle => 'หมวดหมู่ที่จำไว้';

  @override
  String get transactionNotSynced => 'รอซิงก์';

  @override
  String get transactionSyncDelayed => 'บันทึกการเปลี่ยนแปลงไว้ในอุปกรณ์นี้แล้ว แต่ยังไม่ได้ซิงก์ Moneko จะพยายามซิงก์ต่อไป';

  @override
  String get pocketSetBudgetHereFirst => 'ตั้งงบประมาณที่นี่ก่อน';

  @override
  String get categoryDefaultDiningOut => 'อาหารนอกบ้าน';

  @override
  String get categoryDefaultShopping => 'ช้อปปิ้ง';

  @override
  String get categoryDefaultUtilities => 'ค่าสาธารณูปโภค';

  @override
  String get categoryDefaultHousehold => 'ของใช้ในบ้าน';

  @override
  String get categoryDefaultHomeMaintenance => 'ค่าดูแลและซ่อมบ้าน';

  @override
  String get categoryDefaultFuelGas => 'ค่าน้ำมัน';

  @override
  String get categoryDefaultCarMaintenance => 'ค่าบำรุงรักษารถ';

  @override
  String get categoryDefaultHealthcare => 'ค่ารักษาพยาบาล';

  @override
  String get categoryDefaultFitness => 'ออกกำลังกาย';

  @override
  String get categoryDefaultKids => 'ลูก';

  @override
  String get categoryDefaultPets => 'สัตว์เลี้ยง';

  @override
  String get categoryDefaultEducation => 'การศึกษา';

  @override
  String get categoryDefaultEntertainment => 'ความบันเทิง';

  @override
  String get categoryDefaultSubscriptions => 'ค่าสมัครสมาชิก';

  @override
  String get categoryDefaultGiftsAndDonations => 'ของขวัญและเงินบริจาค';

  @override
  String get categoryDefaultTaxesAndFees => 'ภาษีและค่าธรรมเนียม';

  @override
  String get categoryDefaultBonusAndTips => 'โบนัสและทิป';

  @override
  String get categoryDefaultInvestmentIncome => 'รายได้จากการลงทุน';

  @override
  String get categoryDefaultTransportation => 'ค่าเดินทาง';

  @override
  String get categoryDefaultBusinessExpenses => 'งานและธุรกิจ';

  @override
  String get categoryDefaultIncome => 'รายได้อื่น ๆ';

  @override
  String get categoryGroupFoodAndShopping => 'อาหารและช้อปปิ้ง';

  @override
  String get categoryGroupHomeAndLiving => 'บ้านและชีวิตประจำวัน';

  @override
  String get categoryGroupTransportAndTravel => 'การเดินทางและท่องเที่ยว';

  @override
  String get categoryGroupHealthAndFamily => 'สุขภาพและครอบครัว';

  @override
  String get categoryGroupWorkAndEducation => 'งานและการศึกษา';

  @override
  String get categoryGroupLifestyle => 'ไลฟ์สไตล์';

  @override
  String get categoryGroupFinanceAndOthers => 'การเงินและอื่น ๆ';

  @override
  String get resetWaiting => 'กำลังรีเซ็ต ระบบจะพักการบันทึกรายการไว้จนกว่าจะเสร็จ คุณสามารถปิดแอปแล้วกลับมาใหม่ภายหลังได้';

  @override
  String get resetOtherAccount => 'เข้าสู่ระบบอีกครั้งด้วยบัญชีที่เริ่มรีเซ็ต เพื่อดำเนินการให้เสร็จบนอุปกรณ์นี้';

  @override
  String get resetResumeCleanup => 'รีเซ็ตบนอุปกรณ์นี้ให้เสร็จสิ้น';

  @override
  String get resetCheckRetry => 'ตรวจสอบหรือล้างข้อมูลที่เกี่ยวข้องกับการรีเซ็ตไม่สำเร็จ แตะลองอีกครั้งเพื่อดำเนินการต่อ';

  @override
  String get pocketEditCurrentCarry => 'แก้ไขยอดยกมาของเดือนนี้';

  @override
  String get pocketCarryThisCycle => 'ยอดยกมาเดือนนี้';

  @override
  String get pocketCarryUseAutomatic => 'ใช้ยอดที่คำนวณอัตโนมัติ';

  @override
  String get pocketCarryInvalidAmount => 'กรอกจำนวนเงินโดยใช้ทศนิยมไม่เกิน 2 ตำแหน่ง';

  @override
  String get pocketCarrySaveFailed => 'บันทึกยอดยกมาไม่สำเร็จ เปิดงบประมาณอีกครั้งเพื่อตรวจสอบยอดล่าสุด';

  @override
  String get pocketCarryManualAdjustment => 'ปรับยอดยกมาด้วยตนเอง';

  @override
  String get pocketNextCycleCarryLimit => 'วงเงินยกไปเดือนถัดไป';

  @override
  String pocketCarryRemainingPreview(Object amount) {
    return 'ยอดคงเหลือหลังแก้ไข: $amount';
  }

  @override
  String get pocketCarryPendingSync => 'บันทึกยอดยกมาบนอุปกรณ์นี้แล้ว กำลังรอซิงก์';

  @override
  String get recurringReminderCreateHint => 'การเตือนจะไม่สร้างรายการธุรกรรมหรือส่งผลต่อยอดคงเหลือ งบประมาณ หรือรายงาน';

  @override
  String get recurringReminderConversionHint => 'ใช้กับรายการรอบที่ยังไม่ถึงกำหนด รายการที่ถึงกำหนดแล้วจะคงประเภทเดิมไว้';

  @override
  String get recurringReminderConversionUnavailable => 'กำหนดการที่มีการหารค่าใช้จ่าย ตรวจพบจากธนาคาร หรือหยุดแล้ว ไม่สามารถสลับระหว่างการเตือนและธุรกรรมได้';

  @override
  String get recurringReminderLabel => 'การเตือน';

  @override
  String get recurringEnds => 'สิ้นสุด';

  @override
  String get recurringEndsNever => 'ไม่สิ้นสุด';

  @override
  String get recurringEndsOnDate => 'ในวันที่กำหนด';

  @override
  String get recurringEndsAfterCount => 'หลังครบจำนวนครั้งที่กำหนด';

  @override
  String get recurringEndsAfterOccurrences => 'ตามจำนวนครั้ง';

  @override
  String recurringEndsAfterTimes(num count, Object formattedCount) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'หลังครบ $formattedCount ครั้ง',
    );
    return '$_temp0';
  }

  @override
  String get recurringOccurrences => 'รอบที่เกิดซ้ำ';

  @override
  String get recurringOccurrenceCount => 'จำนวนครั้ง';

  @override
  String get recurringOccurrenceCountInvalid => 'กรอกจำนวนเต็มตั้งแต่ 1 ถึง 10,000';

  @override
  String recurringOccurrenceProgress(Object date, Object elapsed, Object total) {
    return 'ถึงกำหนดแล้ว $elapsed จาก $total ครั้ง · ล่าสุด $date';
  }

  @override
  String get recurringStopSchedule => 'หยุดกำหนดการ';

  @override
  String get recurringStopScheduleDescription => 'ระบบจะไม่กำหนดรอบใหม่ ประวัติและรายการที่ถึงกำหนดแล้วจะยังคงอยู่';

  @override
  String get recurringStoppedSchedule => 'หยุดแล้ว';

  @override
  String get recurringCompletedSchedule => 'เสร็จสิ้น';

  @override
  String get recurringChangeSchedule => 'เปลี่ยนกำหนดการ';

  @override
  String get recurringScheduleLockedHint => 'กำหนดการนี้มีรายการที่ถึงกำหนดหรือบันทึกแล้ว เลือกเปลี่ยนกำหนดการเพื่อปรับการทำซ้ำตั้งแต่วันที่ในอนาคต';

  @override
  String recurringReplaceScheduleDescription(Object date) {
    return 'กำหนดการเดิมจะเก็บรายการที่ถึงกำหนดและบันทึกแล้วไว้ จากนั้นจะหยุดลง กำหนดการใหม่จะเริ่มในวันที่ $date';
  }

  @override
  String get recurringReplacementCount => 'จำนวนครั้งในกำหนดการใหม่';

  @override
  String get recurringReplacementCountRequired => 'ไม่มีรอบที่กำหนดไว้เหลือแล้ว ระบุจำนวนครั้งที่ต้องการให้กำหนดการใหม่ทำซ้ำ';

  @override
  String recurringReplacementEndsOn(Object date) {
    return 'กำหนดการใหม่จะใช้วันสิ้นสุดเดิมคือ $date';
  }

  @override
  String get recurringHasHistoryCannotDelete => 'กำหนดการนี้มีประวัติอยู่ จึงไม่สามารถลบได้ ให้หยุดกำหนดการแทน';

  @override
  String get recurringMarkDone => 'ทำเครื่องหมายว่าเสร็จแล้ว';

  @override
  String recurringCompletedOn(Object date) {
    return 'เสร็จแล้วเมื่อ $date';
  }

  @override
  String get recurringUndoCompletion => 'ทำเครื่องหมายว่ายังไม่เสร็จ';

  @override
  String get recurringScheduleChangePending => 'การเปลี่ยนกำหนดการกำลังรอซิงก์';

  @override
  String get recurringItemType => 'ประเภทรายการที่เกิดซ้ำ';

  @override
  String get recurringBillsAndSubscriptions => 'บิลและค่าสมัครสมาชิก';

  @override
  String get recurringReminders => 'การเตือน';

  @override
  String get recurringTourTabsDescriptionClassified => 'สลับดูรายการที่เกิดซ้ำทั้งหมด บิลและค่าสมัครสมาชิก รายได้ และการเตือน';

  @override
  String activeIncomeSourceCount(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'แหล่งรายได้ที่ใช้งานอยู่ $count แหล่ง',
      one: 'แหล่งรายได้ที่ใช้งานอยู่ 1 แหล่ง',
    );
    return '$_temp0';
  }

  @override
  String activeReminderCount(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'การเตือนที่ใช้งานอยู่ $count รายการ',
      one: 'การเตือนที่ใช้งานอยู่ 1 รายการ',
    );
    return '$_temp0';
  }

  @override
  String get recurringActiveReminders => 'การเตือนที่ใช้งานอยู่';

  @override
  String recurringRemindersDueThisMonth(Object count) {
    return 'ครบกำหนดเดือนนี้ $count รายการ';
  }

  @override
  String get noRecurringItems => 'ยังไม่มีรายการที่เกิดซ้ำ';

  @override
  String get setupRecurringItems => 'เพิ่มบิล ค่าสมัครสมาชิก รายได้ และการเตือนที่เกิดซ้ำเป็นประจำ';

  @override
  String get addRecurringItem => 'เพิ่มรายการที่เกิดซ้ำ';

  @override
  String get noBillsOrSubscriptions => 'ยังไม่มีบิลหรือค่าสมัครสมาชิก';

  @override
  String get addBillOrSubscription => 'เพิ่มบิลหรือค่าสมัครสมาชิก';

  @override
  String get noRecurringReminders => 'ยังไม่มีการเตือน';

  @override
  String get setupRecurringReminders => 'รับการเตือนสำหรับสิ่งที่ต้องทำเป็นประจำ การเตือนจะไม่สร้างรายการธุรกรรมหรือส่งผลต่อยอดคงเหลือ';

  @override
  String get addRecurringReminder => 'เพิ่มการเตือน';

  @override
  String get createSpaceTypeHelp => 'พื้นที่ส่วนตัวมีไว้สำหรับคุณเท่านั้น ส่วนพื้นที่ที่แชร์ร่วมกันให้สมาชิกดูและเพิ่มรายการธุรกรรมได้';

  @override
  String get createSpaceSharedHelp => 'เชิญคนอื่นมาดูและเพิ่มรายการธุรกรรมร่วมกัน';

  @override
  String get createSpaceOneSubscription => 'Plus เพียงแพ็กเกจเดียว';

  @override
  String createSpaceSharingAllowance(Object count) {
    return 'ครอบคลุมสมาชิกที่มีสิทธิ์สูงสุด $count คน';
  }

  @override
  String get createSpaceSeatCountUnavailable => 'ไม่สามารถดูจำนวนสิทธิ์ปัจจุบันได้';

  @override
  String get createSpaceSharingHelp => 'แพ็กเกจ Plus หนึ่งแพ็กเกจครอบคลุมสมาชิกที่มีสิทธิ์ได้สูงสุด 5 คนรวมทุกพื้นที่ แม้ใช้สิทธิ์ครบแล้วก็ยังเชิญคนอื่นได้';

  @override
  String get createSpaceAutoSplitOn => 'แบ่งรายจ่ายใหม่ให้สมาชิกโดยอัตโนมัติ';

  @override
  String get createSpaceAutoSplitOff => 'แบ่งรายจ่ายด้วยตนเอง';

  @override
  String createSpaceCoverImageOption(Object number) {
    return 'ภาพปก $number';
  }

  @override
  String createSpaceSeatRemaining(Object count) {
    return 'เหลืออีก $count สิทธิ์';
  }

  @override
  String createSpaceSeatsRemaining(Object count) {
    return 'เหลืออีก $count สิทธิ์';
  }

  @override
  String get createSpaceSeatSharingRequiresPlus => 'ใช้ Plus เพื่อแชร์สิทธิ์ให้สมาชิก';

  @override
  String createSpaceSeatCountLastKnown(Object status) {
    return '$status (ข้อมูลล่าสุดที่ทราบ)';
  }

  @override
  String get expenseActivityTitle => 'สถานะการบันทึกรายจ่าย';

  @override
  String expenseActivityProcessing(Object count) {
    return 'กำลังประมวลผล $count รายการ';
  }

  @override
  String expenseActivityAttention(num count) {
    return '$count รายการต้องตรวจสอบ';
  }

  @override
  String expenseActivityAdded(num count) {
    return 'เพิ่มแล้ว $count รายการ';
  }

  @override
  String get expenseActivityCaughtUp => 'เรียบร้อยทั้งหมดแล้ว';

  @override
  String get expenseActivityAddAnother => 'เพิ่มรายจ่ายอีก';

  @override
  String get expenseActivityReceipt => 'รูปใบเสร็จ';

  @override
  String get expenseActivityVoice => 'บันทึกรายจ่ายด้วยเสียง';

  @override
  String get expenseActivityQueued => 'รอประมวลผล';

  @override
  String get expenseActivitySaveFailed => 'บันทึกไม่สำเร็จ';

  @override
  String createSpaceSharePlusWithMembers(Object limit) {
    return 'สมาชิก Plus เพียงแพ็กเกจเดียว ใช้ได้ทั้งคุณและสมาชิกที่เข้าเงื่อนไขอีกสูงสุด $limit คน เมื่อเข้าร่วมพื้นที่ สมาชิกจะได้รับสิทธิ์ Plus ของคุณโดยอัตโนมัติ';
  }

  @override
  String get createSpaceJoinOnOwnPlan => 'แม้สิทธิ์การแชร์จะเต็มแล้ว คนอื่นก็ยังเข้าร่วมได้ด้วยแพ็กเกจของตัวเอง';

  @override
  String get createSpacePrivateSubtitle => 'จัดการเงินของคุณเอง';

  @override
  String get createSpaceSharedSubtitle => 'จัดการเงินร่วมกัน';

  @override
  String get createSpaceAutoSplitSubtitle => 'แบ่งรายจ่ายใหม่โดยอัตโนมัติ';

  @override
  String get createSpaceSharePlusTitle => 'แชร์สิทธิ์ Plus ของคุณ';

  @override
  String get createSpaceSharePlusSummary => 'แพ็กเกจเดียว ใช้ได้หลายคน';

  @override
  String createSpaceSharePlusLimit(num limit) {
    return 'แพ็กเกจเดียว แชร์ได้อีกสูงสุด $limit คน';
  }

  @override
  String get createSpaceSeatsAvailable => 'สิทธิ์การแชร์ที่เหลือ';

  @override
  String get createSpaceSeatsFull => 'ใช้สิทธิ์การแชร์ครบแล้ว';

  @override
  String get createSpacePlusSharingHelp => 'สมาชิกที่เข้าเงื่อนไขจะได้รับสิทธิ์ Plus ที่คุณใช้งานอยู่โดยอัตโนมัติเมื่อเข้าร่วมพื้นที่ แม้สิทธิ์การแชร์จะเต็มแล้ว คนอื่นก็ยังเข้าร่วมได้ด้วยแพ็กเกจของตัวเอง';

  @override
  String get pocketCategoriesOptionalHint => 'แตะเพื่อเลือกหมวดหมู่ (ไม่บังคับ)';

  @override
  String get pocketIncludeOtherCurrencies => 'รวมสกุลเงินอื่นด้วย';

  @override
  String pocketIncludeOtherCurrenciesHint(Object currency) {
    return 'แปลงเป็น $currency ตามอัตราแลกเปลี่ยน ณ วันที่ของแต่ละรายการ';
  }

  @override
  String get pocketFeatureNotActiveError => 'ตัวเลือกนี้ยังไม่พร้อมใช้งานในพื้นที่นี้';

  @override
  String get pocketClientUpgradeRequiredError => 'สมาชิกทุกคนในพื้นที่นี้ต้องอัปเดต Moneko เป็นเวอร์ชันล่าสุดเพื่อใช้ฟีเจอร์นี้';

  @override
  String get pocketAddExpenses => 'เพิ่มรายจ่าย';

  @override
  String get pocketAddExpensesEmpty => 'ไม่มีรายจ่ายอื่นในช่วงนี้';

  @override
  String get pocketRemoveFromPocket => 'นำออกจากงบประมาณ';

  @override
  String pocketRemovedCount(Object count) {
    return 'นำออกแล้ว ($count)';
  }

  @override
  String get pocketAddBack => 'เพิ่มกลับ';

  @override
  String get pocketNoExchangeRate => 'ยังไม่รวมในยอด — ไม่มีอัตราแลกเปลี่ยน';

  @override
  String pocketApproximateAmount(Object amount) {
    return 'ประมาณ $amount';
  }

  @override
  String pocketTrackCategoryInPocket(Object category) {
    return 'ติดตามรายจ่ายทั้งหมดในหมวดหมู่ $category ด้วยงบประมาณ';
  }

  @override
  String get pocketAddToPocket => 'เพิ่มในงบประมาณ';

  @override
  String pocketAddedToPocket(Object pocket) {
    return 'เพิ่มใน $pocket แล้ว';
  }

  @override
  String get transactionPocketsNone => 'ไม่เลือก';

  @override
  String get transactionPocketsUnavailable => 'ไม่มีงบประมาณสำหรับสกุลเงินนี้';

  @override
  String pocketConversionMissing(num count) {
    return 'ยังไม่รวมรายจ่าย $count รายการในยอด — ไม่มีอัตราแลกเปลี่ยน';
  }

  @override
  String get pocketConversionEstimated => 'รวมยอดที่แปลงสกุลเงินโดยประมาณ';

  @override
  String get reportIssue => 'รายงานปัญหา';

  @override
  String get issueReportSending => 'กำลังส่งรายงานการวินิจฉัย...';

  @override
  String get issueReportSent => 'ส่งรายงานเรียบร้อยแล้ว ขอบคุณ!';

  @override
  String get issueReportFailed => 'ยังยืนยันการส่งรายงานไม่ได้ โปรดลองอีกครั้ง';

  @override
  String get pocketSaveRejectedNotActive => 'ยังไม่ได้บันทึก: ขณะนี้ยังไม่สามารถใช้ฟีเจอร์งบประมาณในพื้นที่นี้ได้';

  @override
  String get pocketSaveRejectedUpgrade => 'ยังไม่ได้บันทึก: สมาชิกทุกคนในพื้นที่นี้ต้องใช้ Moneko เวอร์ชันล่าสุด';

  @override
  String get pocketSaveRejectedNotFound => 'ยังไม่ได้บันทึก: งบประมาณนี้ไม่ครอบคลุมวันที่ของรายจ่าย';

  @override
  String get pocketSaveRejectedIneligible => 'ยังไม่ได้บันทึก: ไม่สามารถเพิ่มรายการนี้ในงบประมาณได้';

  @override
  String get pocketSaveRejectedGeneric => 'ยังไม่ได้บันทึก: เพิ่มรายจ่ายในงบประมาณไม่สำเร็จ';

  @override
  String get aiPocketOptional => 'งบประมาณ (ไม่บังคับ)';

  @override
  String get aiPocketNone => 'ไม่เลือกงบประมาณ';

  @override
  String aiDestinationConflictWallet(Object requested, Object selected) {
    return 'คุณเลือก $selected แต่ข้อมูลที่ป้อนระบุ $requested ต้องการใช้กระเป๋าเงินไหน';
  }

  @override
  String aiDestinationConflictCurrency(Object currency, Object wallet) {
    return '$wallet ไม่รองรับสกุลเงิน $currency ต้องการบันทึกโดยไม่เลือกกระเป๋าเงินไหม';
  }

  @override
  String get aiDestinationConflictUnavailable => 'กระเป๋าเงินที่เลือกไม่สามารถใช้งานได้แล้ว ต้องการบันทึกโดยไม่เลือกกระเป๋าเงินไหม';

  @override
  String get aiSaveWithoutWallet => 'บันทึกโดยไม่เลือกกระเป๋าเงิน';

  @override
  String get aiNoPockets => 'ยังไม่มีงบประมาณ';

  @override
  String aiPocketChipSemantics(Object pocket) {
    return 'งบประมาณ: $pocket';
  }

  @override
  String get transactionPocketLabel => 'งบประมาณ';

  @override
  String get pocketAutoAddOtherCurrencies => 'เพิ่มรายจ่ายสกุลเงินอื่นโดยอัตโนมัติ';

  @override
  String pocketAutoAddOtherCurrenciesHint(Object currency) {
    return 'รายจ่ายสกุลเงินอื่นที่ตรงกับหมวดหมู่ที่เลือกจะถูกเพิ่มโดยอัตโนมัติ และแปลงเป็น $currency ตามอัตราแลกเปลี่ยนของวันที่ใช้จ่ายแต่ละรายการ ส่วนรายจ่ายที่คุณเพิ่มในงบประมาณเองจะนับรวมไม่ว่าจะเป็นสกุลเงินใด';
  }

  @override
  String get pocketExplicitOnlyHint => 'นับรวมเฉพาะในงบประมาณที่คุณเลือกที่นี่';

  @override
  String get pocketTrackAutomatically => 'ติดตามอัตโนมัติ';

  @override
  String get pocketSaveReviewTitle => 'ยังไม่ได้บันทึก';

  @override
  String get pocketSaveReviewNotActive => 'ขณะนี้ยังเพิ่มรายจ่ายในงบประมาณของพื้นที่นี้ไม่ได้ บันทึกรายจ่ายโดยไม่เลือกงบประมาณ หรือลองอีกครั้งภายหลัง';

  @override
  String get pocketSaveReviewUpgrade => 'สมาชิกทุกคนในพื้นที่นี้ต้องใช้ Moneko เวอร์ชันล่าสุดจึงจะเพิ่มรายจ่ายในงบประมาณได้ บันทึกโดยไม่เลือกงบประมาณ หรือลองอีกครั้งในภายหลัง';

  @override
  String get pocketSaveReviewNotFound => 'งบประมาณนี้ไม่ครอบคลุมวันที่ของรายจ่าย เปลี่ยนวันที่หรือเลือกงบประมาณอื่น แล้วบันทึก';

  @override
  String get pocketSaveReviewIneligible => 'ไม่สามารถเพิ่มรายการนี้ในงบประมาณได้ บันทึกโดยไม่เลือกงบประมาณ';

  @override
  String get pocketSaveReviewGeneric => 'เพิ่มรายจ่ายในงบประมาณไม่สำเร็จ เลือกงบประมาณอื่นหรือบันทึกโดยไม่เลือกงบประมาณ';

  @override
  String get pocketSaveReviewFix => 'แก้ไข';

  @override
  String get pocketSaveReviewDiscard => 'ทิ้งรายการ';

  @override
  String get pocketSaveReviewStale => 'รายจ่ายนี้ได้รับการแก้ไขแล้ว เปิดรายการอีกครั้งเพื่อตรวจสอบ';

  @override
  String get showInvitationQr => 'แสดงคิวอาร์โค้ด';

  @override
  String get invitationQrCode => 'คิวอาร์โค้ดสำหรับคำเชิญ';

  @override
  String get invitationQrScanHint => 'ใช้กล้องสแกนเพื่อเปิดคำเชิญ';

  @override
  String get shareInvitationQr => 'แชร์รูปคิวอาร์โค้ด';

  @override
  String get downloadInvitationQr => 'ดาวน์โหลดรูปคิวอาร์โค้ด';

  @override
  String get invitationQrSaved => 'บันทึกรูปคิวอาร์โค้ดแล้ว';

  @override
  String get invitationQrExportFailed => 'ส่งออกรูปคิวอาร์โค้ดไม่สำเร็จ ลองอีกครั้ง';

  @override
  String get importCheckingDuplicates => 'กำลังตรวจสอบรายการซ้ำ…';

  @override
  String get settlementPrivateTransaction => 'ธุรกรรมส่วนตัว';

  @override
  String get transactionEditKeptNewer => 'รายการนี้ได้รับการแก้ไขจากที่อื่น การเปลี่ยนแปลงบางส่วนของคุณจึงไม่ได้ถูกนำไปใช้';

  @override
  String get walletChangeNotSaved => 'บันทึกการเปลี่ยนแปลงกระเป๋าเงินไม่สำเร็จ จึงคืนค่าเดิมให้แล้ว';

  @override
  String get transferChangeNotSaved => 'บันทึกการเปลี่ยนแปลงรายการโอนเงินไม่สำเร็จ จึงคืนค่าเดิมให้แล้ว';

  @override
  String get pocketsAiNeedsSpendingHistory => 'ขอข้อมูลรายจ่ายหรือธุรกรรมประจำอีกเล็กน้อย เพื่อแนะนำงบประมาณชุดแรกให้คุณ';

  @override
  String get pocketsAiTooManyPockets => 'AI วางแผนได้สำหรับงบประมาณจำนวนจำกัด ลองรวมหรือลบงบประมาณบางรายการ แล้วลองอีกครั้ง';

  @override
  String get bankRefreshNeedsReconnect => 'เชื่อมต่อธนาคารนี้อีกครั้งเพื่อให้ Moneko ซิงค์ข้อมูลต่อได้';

  @override
  String get recurringMonthlyBreakdownTooltip => 'ดูรายละเอียดรายเดือน';

  @override
  String get recurringMonthlyCurrencyBreakdown => 'รายละเอียดแยกตามสกุลเงิน';

  @override
  String pocketItemsNotAddedToPocket(num count, Object pocket) {
    return 'มี $count รายการที่ไม่ได้เพิ่มใน $pocket';
  }

  @override
  String get nicknamePromptTitle => 'ให้เราเรียกคุณว่าอะไรดี?';

  @override
  String get nicknamePromptDescription => 'สมาชิกที่ใช้พื้นที่ร่วมกับคุณจะเห็นชื่อเล่นของคุณ';

  @override
  String nicknameMaxLength(Object max) {
    return 'ชื่อเล่นมีความยาวได้สูงสุด $max ตัวอักษร';
  }

  @override
  String get nicknameSaveFailed => 'ยังบันทึกชื่อเล่นไม่สำเร็จ โปรดลองอีกครั้ง';

  @override
  String get pocketsPersistentAnnouncementTitle => 'ข่าวดี! ตอนนี้งบประมาณของคุณจะคงอยู่ทุกเดือน';

  @override
  String get pocketsPersistentAnnouncementBody => 'จากนี้ไป งบประมาณและวงเงินรายเดือนที่คุณตั้งไว้จะถูกนำไปใช้ต่อในเดือนถัดไปโดยอัตโนมัติ';

  @override
  String get pocketsPersistentAnnouncementCta => 'เข้าใจแล้ว!';

  @override
  String get importReviewDestinationTitle => 'เลือกตำแหน่งที่จะบันทึก';

  @override
  String get importReviewDestinationDescription => 'คุณไม่สามารถเข้าถึงพื้นที่เดิมที่จะนำเข้ารายการเหล่านี้ได้แล้ว เลือกพื้นที่ที่จะบันทึกรายการเหล่านี้ หรือข้ามไปได้เลย';

  @override
  String get importReviewDestinationPersonal => 'ส่วนตัว';

  @override
  String get importReviewDestinationSpace => 'พื้นที่';

  @override
  String get spaceExpenseManageRestricted => 'เฉพาะผู้ที่เพิ่มรายจ่ายนี้ เจ้าของพื้นที่ หรือผู้ดูแลพื้นที่เท่านั้นที่แก้ไขได้';

  @override
  String get settledExpenseCannotBeDeleted => 'รายจ่ายนี้รวมอยู่ในการชำระยอดที่บันทึกไว้แล้ว จึงไม่สามารถลบได้ หากต้องการยกเลิกการชำระยอดนั้น โปรดติดต่อทีมช่วยเหลือ';

  @override
  String get formerSpaceBalancesTitle => 'ยอดค้างชำระจากพื้นที่ที่คุณออกแล้ว';

  @override
  String get formerSpaceBalancesDescription => 'คุณยังสามารถชำระยอดค้างกับแต่ละคนได้ โดยจะไม่มีการแชร์ข้อมูลอื่นจากพื้นที่เหล่านี้กับคุณ';

  @override
  String formerSpaceBalanceYouOwe(String name, String amount) {
    return 'คุณต้องจ่ายให้ $name $amount';
  }

  @override
  String formerSpaceBalanceOwesYou(String name, String amount) {
    return '$name ต้องจ่ายให้คุณ $amount';
  }

  @override
  String get formerSpaceBalanceUnknownPerson => 'อดีตสมาชิกของพื้นที่';

  @override
  String get formerSpaceBalanceSettle => 'ทำเครื่องหมายว่าชำระแล้ว';

  @override
  String get formerSpaceBalanceSettleConfirmTitle => 'ทำเครื่องหมายว่ายอดนี้ชำระแล้วไหม?';

  @override
  String formerSpaceBalanceSettleConfirmBody(String amount, String name) {
    return 'ระบบจะบันทึกว่ามีการชำระเงินจำนวน $amount ระหว่างคุณกับ $name แล้ว';
  }

  @override
  String get formerSpaceBalanceSettled => 'ชำระยอดเรียบร้อยแล้ว';

  @override
  String get formerSpaceBalanceChanged => 'ยอดค้างชำระมีการเปลี่ยนแปลง ตรวจสอบยอดใหม่แล้วลองอีกครั้ง';

  @override
  String get formerSpaceBalanceSettleFailed => 'บันทึกการชำระยอดไม่สำเร็จ โปรดลองอีกครั้ง';

  @override
  String get importReviewItemAlreadySaved => 'บันทึกแล้ว';

  @override
  String get importReviewItemSkipped => 'ข้ามแล้ว';

  @override
  String get importReviewItemNotSaved => 'บันทึกไม่สำเร็จ';

  @override
  String get pocketExplicitOnlySingleHint => 'นับรวมเฉพาะในงบประมาณที่คุณเลือกที่นี่';

  @override
  String get pocketChooseSingleHint => 'เลือกงบประมาณเพื่อให้รายจ่ายนี้นับรวมในงบประมาณนั้นเท่านั้น';

  @override
  String get transferSentAmount => 'จำนวนเงินที่ส่ง';

  @override
  String get transferReceivedAmount => 'จำนวนเงินที่ได้รับ';

  @override
  String get transferExchangeRate => 'อัตราแลกเปลี่ยน';

  @override
  String get transferFee => 'ค่าธรรมเนียม';

  @override
  String get transferTotalDeducted => 'ยอดหักทั้งหมด';

  @override
  String get transferSuggestedRate => 'อัตราแลกเปลี่ยนที่แนะนำ';

  @override
  String get transferCalculatedRate => 'คำนวณจากจำนวนเงิน';

  @override
  String get transferCustomRate => 'อัตราแลกเปลี่ยนของคุณ';

  @override
  String get transferSavedRate => 'อัตราแลกเปลี่ยนที่บันทึกไว้';

  @override
  String get transferRateUnavailable => 'กรอกอัตราแลกเปลี่ยนหรือยอดเงินทั้งสองยอด';

  @override
  String get transferStaleRate => 'ใช้อัตราแลกเปลี่ยนโดยประมาณที่บันทึกไว้ โปรดตรวจสอบอัตราแลกเปลี่ยนที่ใช้จริง';

  @override
  String get transferFeeExplanation => 'ค่าธรรมเนียมจะถูกหักจากกระเป๋าเงินต้นทางและนับเป็นรายจ่าย';

  @override
  String transferRateAsOf(String date) {
    return 'อัตราแลกเปลี่ยนที่แนะนำ ณ วันที่ $date';
  }

  @override
  String get spaceAccessSaveHeldMessage => 'ยังไม่ได้บันทึก: คุณไม่ได้เป็นสมาชิกของพื้นที่นี้แล้ว';

  @override
  String get spaceAccessSaveReviewMessage => 'คุณไม่ได้เป็นสมาชิกของพื้นที่ที่จะบันทึกรายจ่ายนี้แล้ว จึงยังไม่ได้บันทึก คุณสามารถบันทึกในพื้นที่ส่วนตัวหรือทิ้งรายการนี้ได้';

  @override
  String get spaceAccessSaveToPersonal => 'บันทึกในพื้นที่ส่วนตัว';

  @override
  String get expenseActivityStillSaving => 'กำลังบันทึกรายจ่ายนี้ เมื่อบันทึกเสร็จแล้ว รายการจะเปิดขึ้นโดยอัตโนมัติ';

  @override
  String get expenseActivityCouldNotOpen => 'ขณะนี้ยังเปิดรายจ่ายนี้ไม่ได้ ตรวจสอบการเชื่อมต่ออินเทอร์เน็ตแล้วลองอีกครั้ง';

  @override
  String get recurringPaymentCouldNotOpen => 'เปิดรายการชำระเงินที่เกิดซ้ำนี้ไม่ได้ ตรวจสอบการเชื่อมต่อแล้วลองอีกครั้ง';

  @override
  String get recurringPaymentNoLongerExists => 'ไม่มีรายการชำระเงินที่เกิดซ้ำนี้แล้ว';

  @override
  String get aiEntryAddingTo => 'เพิ่มไปยัง';

  @override
  String get aiPocketAutoTrack => 'ติดตามอัตโนมัติ';

  @override
  String get aiInputBusyWithAnotherInput => 'กำลังวิเคราะห์อีกรายการอยู่ รายการนี้จะได้รับการวิเคราะห์ถัดไป';

  @override
  String get aiInputWaitingToAnalyze => 'รอการวิเคราะห์';

  @override
  String get accountDeletionUnconfirmed => 'ยังยืนยันไม่ได้ว่าบัญชีของคุณถูกลบแล้วหรือไม่ จึงยังไม่ได้ลบอะไรออกจากอุปกรณ์นี้ ตรวจสอบการเชื่อมต่อแล้วลองอีกครั้งนะ';

  @override
  String get notificationCaptureSecureStorageUnavailable => 'เปิดพื้นที่จัดเก็บข้อมูลที่ปลอดภัยบนอุปกรณ์นี้ไม่ได้ ลองปิดแล้วเปิด Moneko ใหม่ แล้วลองอีกครั้งนะ หากยังพบปัญหา ให้ติดต่อทีมช่วยเหลือ';

  @override
  String get recurringSharedSplitReviewRequired => 'หากต้องการเปลี่ยนยอดชำระครั้งถัด ๆ ไป ให้ตรวจสอบการแบ่งจ่ายในหน้าแก้ไขชุดรายการก่อน คุณยังบันทึกยอดครั้งนี้ได้โดยไม่เปลี่ยนยอดในอนาคต';

  @override
  String get aiFileCurrencyMissing => 'ไฟล์นี้ไม่ได้ระบุสกุลเงินของรายการเหล่านี้ สกุลเงินที่คุณเลือกครั้งแรกจะถูกใช้กับรายการที่คล้ายกันด้วย ตรวจสอบทีละรายการก่อนบันทึกนะ';

  @override
  String get aiFileCurrencyMismatch => 'สกุลเงินที่ระบุในไฟล์ไม่ตรงกับสกุลเงินที่ใช้ตอนอ่านไฟล์ เลือกสกุลเงินตามที่ระบุในไฟล์เพื่ออ่านใหม่';

  @override
  String get transactionWalletArchived => 'กระเป๋าเงินนี้ถูกเก็บเข้าคลังแล้ว เลือกกระเป๋าเงินใบอื่นเพื่อดำเนินการต่อ';

  @override
  String get walletDeleteProtected => 'กระเป๋าเงินนี้ได้รับการป้องกัน จึงลบไม่ได้';

  @override
  String get walletSpaceManageRestricted => 'เฉพาะผู้ที่เพิ่มกระเป๋าเงินนี้ เจ้าของสเปซ หรือผู้ดูแลสเปซเท่านั้นที่เก็บเข้าคลังหรือลบได้';

  @override
  String get walletDeletePendingChanges => 'การเปลี่ยนแปลงของกระเป๋าเงินนี้บนอุปกรณ์ยังซิงค์ไม่เสร็จ ลองอีกครั้งหลังซิงค์เสร็จนะ';

  @override
  String get recurringSpaceManageRestricted => 'เฉพาะผู้ที่เพิ่มรายการชำระเงินที่เกิดซ้ำนี้ เจ้าของสเปซ หรือผู้ดูแลสเปซเท่านั้นที่แก้ไขได้';

  @override
  String get pocketsCopyOfflineFailed => 'คัดลอกพ็อกเก็ตขณะออฟไลน์ไม่ได้ ลองอีกครั้งเมื่อกลับมาออนไลน์นะ';

  @override
  String get pocketsAiPlanOfflineFailed => 'นำแผนไปใช้ขณะออฟไลน์ไม่ได้ ลองอีกครั้งเมื่อกลับมาออนไลน์นะ';

  @override
  String get pocketsEarlierChangeSyncing => 'การเปลี่ยนแปลงพ็อกเก็ตก่อนหน้านี้ยังซิงค์อยู่ รอสักครู่แล้วลองอีกครั้งนะ';

  @override
  String pocketsEarlierChangeNeedsReview(Object reviewTitle) {
    return 'เปิด \"$reviewTitle\" ในหน้าพ็อกเก็ตเพื่อตรวจสอบการเปลี่ยนแปลงก่อนหน้านี้ แล้วลองอีกครั้งนะ';
  }

  @override
  String get pocketsMonthAlreadyPlanned => 'เดือนนี้มีแผนอยู่แล้ว คุณแก้ไขแผนได้ในหน้าพ็อกเก็ต';

  @override
  String pocketsAiPlanNeedsReview(Object reviewTitle) {
    return 'แผนของคุณยังอยู่บนอุปกรณ์นี้ เปิด \"$reviewTitle\" ในหน้าพ็อกเก็ตเพื่อตรวจสอบก่อนบันทึก';
  }

  @override
  String pocketsAiCopyNeedsReview(Object reviewTitle) {
    return 'คัดลอกพ็อกเก็ตจากเดือนที่แล้วเรียบร้อยแล้ว เปิด \"$reviewTitle\" ในหน้าพ็อกเก็ตเพื่อตรวจสอบก่อนนำแผนไปใช้นะ';
  }

  @override
  String get pocketsAiPlanApplyFailed => 'ยังนำแผนไปใช้ไม่ได้ ลองอีกครั้งนะ';

  @override
  String get pocketsAiCopiedApplyAgain => 'คัดลอกพ็อกเก็ตของเดือนที่แล้วเรียบร้อยแล้ว แตะ \"นำไปใช้\" อีกครั้ง';

  @override
  String get pocketsAiStillSaving => 'กำลังบันทึกพ็อกเก็ตของคุณอยู่ รอสักครู่แล้วลองอีกครั้งนะ';

  @override
  String get householdInviteExpired => 'คำเชิญนี้หมดอายุแล้ว ขอให้สมาชิกในสเปซส่งคำเชิญใหม่ให้คุณได้เลย';

  @override
  String get householdInviteRevoked => 'คำเชิญนี้ถูกยกเลิกแล้ว ขอให้สมาชิกในสเปซส่งคำเชิญใหม่ให้คุณได้เลย';

  @override
  String get householdInviteAlreadyUsed => 'คำเชิญนี้ถูกใช้แล้ว ขอให้สมาชิกในสเปซส่งคำเชิญใหม่ให้คุณได้เลย';

  @override
  String get householdInviteNoLongerValid => 'คำเชิญนี้ใช้ไม่ได้แล้ว ขอให้สมาชิกในสเปซส่งคำเชิญใหม่ให้คุณได้เลย';

  @override
  String get householdInviteNotFound => 'ลิงก์คำเชิญนี้ไม่ถูกต้อง ตรวจสอบลิงก์หรือขอคำเชิญใหม่ได้เลย';

  @override
  String get householdInvitePrivateSpace => 'สเปซนี้เป็นส่วนตัว จึงเข้าร่วมผ่านลิงก์คำเชิญไม่ได้';

  @override
  String get householdInviteFailed => 'ยังรับคำเชิญไม่สำเร็จ ลองเปิดลิงก์อีกครั้งในภายหลังนะ';

  @override
  String memberReminderCooldownUntil(Object name, Object time) {
    return 'คุณส่งข้อความเตือนถึง $name แล้ว ส่งอีกครั้งได้หลัง $time';
  }

  @override
  String get spaceLeave => 'ออกจากสเปซ';

  @override
  String spaceLeaveConfirmTitle(Object name) {
    return 'ออกจาก \"$name\" ใช่ไหม?';
  }

  @override
  String get spaceLeaveConfirmBody => 'หลังออกจากสเปซ คุณจะไม่เห็นสเปซนี้และรายการที่แชร์กันแล้ว ยอดค้างชำระระหว่างคุณกับสมาชิกจะยังอยู่ และคุณยังเคลียร์บิลได้';

  @override
  String get spaceLeaveUnsyncedWarning => 'หลังออกจากสเปซ การเปลี่ยนแปลงบนอุปกรณ์นี้ที่ยังไม่ได้ซิงค์อาจไม่ถูกนำไปใช้ หากเป็นเช่นนั้น รายการใหม่จะยังถูกเก็บไว้ ให้คุณเลือกบันทึกไว้ใน \"ส่วนตัว\" หรือทิ้งได้';

  @override
  String spaceLeft(Object name) {
    return 'คุณออกจาก \"$name\" แล้ว';
  }

  @override
  String get spaceLeaveFailed => 'ยังออกจากสเปซนี้ไม่ได้ ลองอีกครั้งนะ';

  @override
  String removeMemberConfirm(Object name) {
    return 'นำ $name ออกจากสเปซนี้ใช่ไหม?';
  }

  @override
  String get walletTransferClientUpdateRequired => 'การแก้ไขของคุณไม่ได้ระบุยอดรับหรือค่าธรรมเนียมของการโอนนี้ จึงไม่ได้บันทึกการเปลี่ยนแปลง เปิดรายการโอนแล้วแก้ไขอีกครั้งนะ';

  @override
  String get walletTransferFeeConflict => 'มีการแก้ไขค่าธรรมเนียมของรายการโอนนี้แยกต่างหาก จึงไม่ได้บันทึกการเปลี่ยนแปลงของคุณ เปิดรายการโอนแล้วลองอีกครั้งนะ';

  @override
  String get walletTransferFeeSettled => 'ค่าธรรมเนียมของการโอนนี้รวมอยู่ในยอดเคลียร์บิลที่บันทึกไว้แล้ว จึงแก้ไขหรือลบรายการโอนไม่ได้ หากต้องการยกเลิกการเคลียร์บิล ให้ติดต่อทีมช่วยเหลือ';

  @override
  String get walletTransferDeleted => 'รายการโอนนี้ถูกลบแล้ว จึงไม่ได้บันทึกการเปลี่ยนแปลงของคุณ';

  @override
  String get walletTransferFeeSplit => 'ค่าธรรมเนียมของการโอนนี้ถูกแบ่งกันจ่ายในสเปซของรายการโอน แก้ไขการแบ่งค่าธรรมเนียมก่อนนะ';

  @override
  String get recurringPaymentAlreadyRemoved => 'นำรายการชำระเงินนี้ออกไปแล้ว ตอนนี้คุณจะเห็นรายละเอียดล่าสุด';

  @override
  String get makeRecurring => 'ตั้งเป็นรายการประจำ';

  @override
  String paidTimes(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ชำระแล้ว $count ครั้ง',
    );
    return '$_temp0';
  }

  @override
  String receivedTimes(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ได้รับแล้ว $count ครั้ง',
    );
    return '$_temp0';
  }

  @override
  String get recurringSuggestionDismiss => 'ซ่อน';

  @override
  String get recurringSuggestionDismissed => 'ซ่อนคำแนะนำแล้ว';

  @override
  String get recurringSuggestionUndo => 'เลิกทำ';

  @override
  String get recurringSuggestionGone => 'คำแนะนำนี้ไม่มีอยู่แล้ว';

  @override
  String get spaceSaveAlreadySavedMessage => 'รายการนี้บันทึกไว้ในสเปซแล้วก่อนที่คุณจะออก จึงไม่แสดงที่นี่อีก';

  @override
  String get importUnreadableExcelMessage => 'เปิดไฟล์ Excel นี้ที่นี่ไม่ได้ บันทึกเป็น .xlsx หรือ CSV แล้วลองอีกครั้ง หรือเลือก \"นำเข้าในเบื้องหลัง\"';

  @override
  String get importAddedToExistingSeries => 'เพิ่มในรายการชำระเงินที่เกิดซ้ำที่มีอยู่แล้ว';

  @override
  String get importAlreadyRecorded => 'บันทึกไว้แล้ว';

  @override
  String get importStillQueued => 'ข้อมูลสำหรับนำเข้าถูกบันทึกไว้บนอุปกรณ์นี้แล้ว ระบบจะนำเข้าให้เสร็จโดยอัตโนมัติ';

  @override
  String get importRowsNotSavedMessage => 'บันทึกรายการที่นำเข้าบางรายการไม่ได้ คุณลองอีกครั้งหรือทิ้งรายการที่ยังไม่ได้บันทึกได้';

  @override
  String deleteSpaceDescription(Object space) {
    return 'ลบ $space หรือไม่? สเปซนี้จะถูกลบสำหรับสมาชิกทุกคน รวมถึงกระเป๋าเงิน พ็อกเก็ต การโอน การหารบิล และประวัติเคลียร์บิล ธุรกรรมของสมาชิกแต่ละคนจะย้ายไปยังพื้นที่ส่วนตัวของคนนั้น การดำเนินการนี้ไม่สามารถย้อนกลับได้';
  }

  @override
  String get deleteWalletWarning => 'การดำเนินการนี้จะลบกระเป๋าเงินพร้อมธุรกรรมและการโอนทั้งหมดอย่างถาวร และยกเลิกการเชื่อมต่อบัญชีธนาคารที่ผูกไว้ การโอนเหล่านั้นจะหายไปจากกระเป๋าเงินอื่นของคุณด้วย ทำให้ยอดคงเหลือเปลี่ยนไป หากต้องการเก็บไว้ ให้ใช้ \"เก็บถาวร\" แทน การดำเนินการนี้ไม่สามารถย้อนกลับได้';

  @override
  String get onboardingIntentTitle => 'คุณอยากใช้ Moneko ทำอะไร?';

  @override
  String get onboardingIntentBudget => 'ตั้งงบประมาณ';

  @override
  String get onboardingIntentBudgetHint => 'กำหนดว่าเดือนนี้ใช้ได้เท่าไหร่';

  @override
  String get onboardingIntentTrack => 'ติดตามรายจ่าย';

  @override
  String get onboardingIntentTrackHint => 'เพิ่มรายจ่ายหรือนำเข้าธุรกรรม';

  @override
  String get onboardingIntentSplit => 'หารค่าใช้จ่ายกับคนอื่น';

  @override
  String get onboardingIntentSplitHint => 'แชร์ค่าใช้จ่ายและดูว่าใครค้างใครเท่าไหร่';

  @override
  String get onboardingIntentJoin => 'เข้าร่วมสเปซกองกลาง';

  @override
  String get onboardingIntentJoinHint => 'เปิดคำเชิญหรือสเปซที่คุณเข้าร่วมแล้ว';

  @override
  String get onboardingExploreDemo => 'ลองดูเดโม';

  @override
  String get onboardingTrackTitle => 'คุณอยากเริ่มแบบไหน?';

  @override
  String get onboardingTrackAddHint => 'พิมพ์ พูด หรือถ่ายรูป';

  @override
  String get onboardingTrackImport => 'นำเข้าธุรกรรม';

  @override
  String get onboardingTrackImportHint => 'ใช้ไฟล์จากธนาคารหรือแอปอื่น';

  @override
  String get onboardingJoinTitle => 'เปิดสเปซกองกลางของคุณ';

  @override
  String get onboardingJoinSubtitle => 'วางลิงก์คำเชิญที่คุณได้รับ หรือเปิดสเปซที่คุณเข้าร่วมแล้ว';

  @override
  String get onboardingJoinLinkLabel => 'ลิงก์คำเชิญ';

  @override
  String get onboardingJoinLinkInvalid => 'นี่ไม่ใช่ลิงก์คำเชิญของ Moneko คัดลอกลิงก์ทั้งหมดแล้วลองอีกครั้ง';

  @override
  String get onboardingJoinOpenLink => 'เปิดคำเชิญ';

  @override
  String get onboardingJoinAlready => 'ฉันเข้าร่วมแล้ว';

  @override
  String get spaceLinkGuestInviteTitle => 'คุณได้รับคำเชิญ';

  @override
  String get spaceLinkGuestInviteBody => 'สร้างบัญชีหรือเข้าสู่ระบบเพื่อเข้าร่วม ก่อนหน้านั้นจะไม่มีการแชร์ข้อมูลใดๆ';

  @override
  String get spaceLinkGuestSpaceTitle => 'เปิดสเปซกองกลางของคุณ';

  @override
  String get spaceLinkGuestSpaceBody => 'เข้าสู่ระบบด้วยบัญชีที่คุณใช้เข้าร่วม';

  @override
  String get spaceLinkOpening => 'กำลังเปิดสเปซของคุณ';

  @override
  String get spaceLinkPickTitle => 'คุณต้องการเปิดสเปซไหน?';

  @override
  String get spaceLinkNotMemberTitle => 'คุณไม่ได้อยู่ในสเปซนี้';

  @override
  String get spaceLinkNotMemberBody => 'บัญชีนี้ไม่ได้เป็นสมาชิก ขอคำเชิญจากคนในสเปซ หรือใช้บัญชีที่คุณเข้าร่วมไว้';

  @override
  String get spaceLinkNoneTitle => 'บัญชีนี้ไม่มีสเปซกองกลาง';

  @override
  String get spaceLinkNoneBody => 'คุณอาจเข้าร่วมด้วยบัญชีอื่น หรือจะขอลิงก์คำเชิญใหม่ก็ได้';

  @override
  String get spaceLinkFailedTitle => 'เชื่อมต่อ Moneko ไม่ได้';

  @override
  String get spaceLinkFailedBody => 'ลิงก์ของคุณบันทึกไว้แล้ว ตรวจสอบการเชื่อมต่อแล้วลองอีกครั้ง';

  @override
  String get spaceLinkUseAnotherAccount => 'ใช้บัญชีอื่น';

  @override
  String get spaceLinkContinueWithout => 'ไปที่ Moneko ต่อ';

  @override
  String get accountCheckLoading => 'กำลังเตรียมบัญชีของคุณ';

  @override
  String get accountCheckFailedTitle => 'โหลดบัญชีของคุณไม่ได้';

  @override
  String get accountCheckFailedBody => 'ข้อมูลของคุณปลอดภัย ตรวจสอบการเชื่อมต่อแล้วลองอีกครั้ง';

  @override
  String get onboardingBudgetSetupTitle => 'ตั้งงบรายเดือนของคุณ';

  @override
  String get onboardingBudgetSetupBody => 'เลือกสกุลเงิน แล้วใส่จำนวนเงินถ้าทราบ';

  @override
  String get onboardingBudgetAmountLabel => 'จำนวนเงินต่อเดือน';

  @override
  String get onboardingBudgetAmountUnknown => 'ไม่แน่ใจใช่ไหม? เว้นว่างไว้ แล้วเราจะแนะนำให้';

  @override
  String get onboardingBudgetSeePlan => 'ดูแผนของฉัน';

  @override
  String get onboardingBudgetPlanTitle => 'แผนเริ่มต้นของคุณ';

  @override
  String get onboardingBudgetEstimate => 'จำนวนนี้เป็นค่าประมาณ แตะเพื่อใส่จำนวนของคุณเอง';

  @override
  String get onboardingBudgetOwnAmount => 'อิงจากจำนวนเงินที่คุณใส่ แตะเพื่อเปลี่ยน';

  @override
  String get onboardingBudgetPocketsNote => 'การแบ่งเงินในแต่ละพ็อกเก็ตเป็นเพียงคำแนะนำ คุณแก้ไขภายหลังได้';

  @override
  String get onboardingBudgetChangeAnswers => 'เปลี่ยนคำตอบของฉัน';

  @override
  String get onboardingBudgetOneCategory => 'เริ่มจากหมวดหมู่เดียว';

  @override
  String get onboardingBudgetOneCategoryHint => 'วางแผนเฉพาะสิ่งที่คุณอยากคอยดู';

  @override
  String get onboardingBudgetFullPlan => 'ใช้แผนเต็ม';

  @override
  String get onboardingBudgetPickCategory => 'หมวดหมู่ไหน?';

  @override
  String get onboardingBudgetTooLow => 'ค่าใช้จ่ายที่ทราบแล้วของคุณสูงกว่าจำนวนนี้ เพิ่มจำนวนเงิน หรือติดตามรายจ่ายก่อนแล้วค่อยตั้งงบภายหลัง';

  @override
  String get onboardingBudgetChangeAmount => 'เปลี่ยนจำนวนเงิน';

  @override
  String get onboardingBudgetTrackInstead => 'ติดตามรายจ่ายแทน';

  @override
  String get onboardingBudgetBackToPlan => 'กลับไปที่แผนของฉัน';

  @override
  String get onboardingConfirmPlanSave => 'บันทึกงบของฉัน';

  @override
  String get onboardingConfirmPlanLater => 'ไว้ก่อน';

  @override
  String get onboardingBudgetSavedTitle => 'บันทึกงบของคุณแล้ว';

  @override
  String get onboardingBudgetKeptBody => 'คุณมีพ็อกเก็ตสำหรับเดือนนี้อยู่แล้ว เราจึงเก็บไว้ตามเดิม';

  @override
  String get onboardingAccountBudgetTitle => 'เก็บงบของคุณไว้';

  @override
  String get onboardingAccountBudgetBody => 'สร้างบัญชีเพื่อบันทึกแผนที่คุณเพิ่งทำ';

  @override
  String get onboardingAccountTrackTitle => 'สร้างบัญชีของคุณ';

  @override
  String get onboardingAccountTrackBody => 'รายจ่ายของคุณเป็นส่วนตัว เห็นได้เฉพาะในบัญชีของคุณ';

  @override
  String get onboardingAccountSplitTitle => 'สร้างบัญชีของคุณ';

  @override
  String get onboardingAccountSplitBody => 'จากนั้นตั้งชื่อสเปซแล้วชวนใครสักคน';

  @override
  String get onboardingFirstExpenseTitle => 'เพิ่มรายจ่ายแรกของคุณ';

  @override
  String get onboardingFirstExpenseBody => 'พูดเหมือนเล่าให้เพื่อนฟัง เช่น “ข้าวเที่ยง 60 บาท”';

  @override
  String get onboardingFirstExpenseText => 'พิมพ์หรือพูด';

  @override
  String get onboardingFirstExpensePhoto => 'ถ่ายรูปใบเสร็จ';

  @override
  String get onboardingFirstExpenseDone => 'เพิ่มรายจ่ายแรกของคุณแล้ว';

  @override
  String get onboardingFirstExpenseRefused => 'รายการนี้ไม่ได้บันทึก โปรดลองอีกครั้ง';

  @override
  String get onboardingWaitingToSyncTitle => 'รอการซิงค์';

  @override
  String get onboardingWaitingToSyncBody => 'เก็บไว้ในโทรศัพท์เครื่องนี้แล้ว และจะส่งเมื่อ Moneko เชื่อมต่อเซิร์ฟเวอร์ได้';

  @override
  String onboardingExpenseLogged(Object amount, Object category) {
    return 'บันทึก $amount ในหมวด $category แล้ว';
  }

  @override
  String onboardingPocketLeft(Object amount) {
    return 'พ็อกเก็ตนี้เหลือ $amount ในรอบนี้';
  }

  @override
  String get onboardingImportTitle => 'นำเข้าธุรกรรมของคุณ';

  @override
  String get onboardingImportBody => 'เลือกไฟล์จากธนาคารหรือแอปอื่น คุณจะได้ตรวจทุกแถวก่อนบันทึก';

  @override
  String get onboardingImportStart => 'เลือกไฟล์';

  @override
  String get onboardingImportDone => 'นำเข้าธุรกรรมของคุณแล้ว';

  @override
  String get onboardingSplitTitle => 'แชร์ค่าใช้จ่ายในสเปซ';

  @override
  String get onboardingSplitBody => 'ทุกคนในสเปซกองกลางเพิ่มรายจ่ายและดูได้ว่าใครค้างใครเท่าไหร่';

  @override
  String get onboardingSplitCreate => 'สร้างสเปซกองกลาง';

  @override
  String get onboardingSplitDone => 'สเปซของคุณพร้อมแล้ว';

  @override
  String get onboardingSplitReadyBody => 'ชวนใครสักคนตอนนี้ หรือค่อยชวนภายหลังจากในสเปซ';

  @override
  String get onboardingSplitPick => 'เปิดสเปซที่คุณมีอยู่แล้ว';

  @override
  String onboardingSplitOpen(Object name) {
    return 'เปิด $name';
  }

  @override
  String get onboardingSplitInvite => 'ชวนคนอื่น';

  @override
  String get onboardingDoLater => 'ทำภายหลัง';

  @override
  String get onboardingFeedbackTitle => 'การเริ่มต้นใช้งานเป็นอย่างไรบ้าง?';

  @override
  String onboardingFeedbackStar(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count ดาว',
      one: '1 ดาว',
    );
    return '$_temp0';
  }

  @override
  String get onboardingFeedbackWhyLow => 'ติดปัญหาตรงไหน?';

  @override
  String get onboardingFeedbackWhyFour => 'ขาดอะไรไปถึงไม่ได้ 5 ดาว?';

  @override
  String get onboardingFeedbackPickAll => 'เลือกทุกข้อที่ตรง';

  @override
  String get onboardingFeedbackMore => 'มีอะไรอยากบอกอีกไหม?';

  @override
  String get onboardingFeedbackMoreBroken => 'อะไรที่ใช้งานไม่ได้?';

  @override
  String get onboardingFeedbackMoreMissing => 'ขาดอะไรไป?';

  @override
  String get onboardingFeedbackBudget => 'งบไม่เหมาะกับฉัน';

  @override
  String get onboardingFeedbackExpense => 'เพิ่มรายจ่ายยาก';

  @override
  String get onboardingFeedbackImport => 'นำเข้ายาก';

  @override
  String get onboardingFeedbackSpace => 'ตั้งค่าการแชร์ยาก';

  @override
  String get onboardingFeedbackUnclear => 'ใช้แล้วสับสน';

  @override
  String get onboardingFeedbackLong => 'ใช้เวลานานเกินไป';

  @override
  String get onboardingFeedbackBroken => 'มีบางอย่างใช้ไม่ได้';

  @override
  String get onboardingFeedbackSignUp => 'สมัครยุ่งยาก';

  @override
  String get onboardingFeedbackMissing => 'ขาดฟีเจอร์ที่ต้องการ';

  @override
  String get onboardingFeedbackTrust => 'ไม่มั่นใจเรื่องข้อมูลของฉัน';

  @override
  String get onboardingFeedbackSend => 'ส่งความคิดเห็น';

  @override
  String get onboardingFeedbackFailed => 'ส่งความคิดเห็นของคุณไม่ได้ ลองอีกครั้งหรือข้ามไปก่อน';

  @override
  String get nextActionFinishBudget => 'ตั้งงบให้เสร็จ';

  @override
  String get nextActionFinishBudgetHint => 'แผนของคุณรออยู่';

  @override
  String get nextActionFirstExpense => 'เพิ่มรายจ่าย';

  @override
  String get nextActionFirstExpenseHint => 'ดูว่าพ็อกเก็ตของคุณเหลือเท่าไหร่';

  @override
  String get nextActionNotifications => 'เปิดการแจ้งเตือน';

  @override
  String get nextActionNotificationsHint => 'รู้ทันทีเมื่อมีคนเพิ่มรายจ่ายหรือเคลียร์บิล';

  @override
  String get nextActionNotificationsReturningHint => 'รับการเตือนบิลและอัปเดตจากสเปซบนโทรศัพท์เครื่องนี้';

  @override
  String get pocketNameTakenError => 'เดือนนี้คุณมีพ็อกเก็ตชื่อนี้อยู่แล้ว เลือกชื่ออื่น';

  @override
  String get pocketPlanUpdateExisting => 'อัปเดตรายการที่มีอยู่';

  @override
  String get resetDataWarning => 'การดำเนินการนี้จะลบธุรกรรม งบประมาณ กระเป๋าเงิน และประวัติข้อมูลเชิงลึกส่วนตัวของคุณอย่างถาวร รวมถึงธุรกรรมและแผนพ็อกเก็ตของคุณในสเปซที่ไม่มีคนอื่นอยู่ ส่วนในสเปซส่วนตัว กระเป๋าเงินและการเชื่อมต่อธนาคารของคุณจะถูกลบด้วย ธุรกรรมที่คุณหารกับคนอื่นจะยังอยู่ ยอดที่ค้างกันจึงไม่เปลี่ยน สเปซที่คุณใช้ร่วมกับคนอื่นจะคงเดิม พิมพ์ RESET เพื่อดำเนินการต่อ';

  @override
  String get deleteAccountWarning => 'การดำเนินการนี้จะลบบัญชีและข้อมูลทั้งหมดของคุณอย่างถาวร รวมถึงรายการที่คุณบันทึกไว้ในสเปซ หากคุณเป็นเจ้าของสเปซกองกลาง สมาชิกที่อยู่มานานที่สุดจะเป็นเจ้าของแทน แผนพ็อกเก็ตของคุณในสเปซกองกลางจะตกเป็นของเจ้าของสเปซ การดำเนินการนี้ไม่สามารถย้อนกลับได้ พิมพ์ DELETE เพื่อยืนยัน';

  @override
  String get deleteAccountStoreSubscriptionWarning => 'การลบบัญชีไม่ได้ยกเลิกการสมัครสมาชิกที่ซื้อผ่าน App Store หรือ Google Play โปรดยกเลิกที่นั่นก่อน มิฉะนั้นคุณจะถูกเรียกเก็บเงินต่อไป';

  @override
  String get deleteAccountSubscriptionEndsWarning => 'เมื่อลบบัญชี การสมัครสมาชิกของคุณจะสิ้นสุดทันทีโดยไม่มีการคืนเงิน';

  @override
  String get walletTransferDateInFuture => 'วันที่โอนเป็นวันในอนาคตไม่ได้ เลือกวันนี้หรือวันก่อนหน้า';

  @override
  String importDateOrderQuestion(Object date) {
    return '$date คือวันที่เท่าไร';
  }

  @override
  String get importDateOrderHint => 'ไฟล์นี้ไม่ได้บอกว่าวันหรือเดือนขึ้นก่อน คำตอบของคุณจะใช้กับทุกวันที่ในไฟล์';

  @override
  String get importTypeQuestion => 'รายการเหล่านี้เป็นรายจ่ายหรือรายรับ';

  @override
  String importTypeHint(Object type) {
    return 'ไฟล์นี้ไม่ได้บอกว่า \"$type\" คืออะไร และไม่มียอดใดติดลบ คำตอบของคุณจะใช้กับทุกแถวที่ไม่ทราบประเภท';
  }

  @override
  String get importNoTypeHint => 'ไฟล์นี้ไม่ได้บอกว่ายอดเงินเป็นรายจ่ายหรือรายรับ คำตอบของคุณจะใช้กับทุกยอด ยกเว้นยอดที่มีเครื่องหมายบวก';

  @override
  String get signInFailedTryAgain => 'เข้าสู่ระบบไม่สำเร็จ โปรดลองอีกครั้ง';

  @override
  String heldSettlementTitle(Object amount, Object date) {
    return 'การชำระเงิน $amount, $date';
  }

  @override
  String get heldSettlementReason => 'การชำระเงินนี้ไม่ได้ถูกบันทึก คุณกับคนนี้ไม่ได้อยู่ในสเปซเดียวกันแล้ว หรือสเปซถูกลบไปแล้ว';

  @override
  String get heldSettlementsHeading => 'การชำระเงินที่ยังไม่ได้บันทึก';

  @override
  String get heldSettlementBalanceChanged => 'ยอดคงเหลือเปลี่ยนไปก่อนที่การชำระเงินนี้จะมาถึง จึงไม่ได้ถูกบันทึก ตรวจสอบยอดคงเหลือ แล้วบันทึกอีกครั้งหากยังไม่มีรายการนี้';

  @override
  String get heldSettlementOwnerUnknown => 'ส่งการชำระเงินที่บันทึกไว้ในอุปกรณ์นี้ไม่ได้ เพราะไม่ทราบว่าเป็นของบัญชีใด ตรวจสอบยอดคงเหลือ แล้วบันทึกอีกครั้งหากยังไม่มีรายการนี้';

  @override
  String get settlementWaitsForPayment => 'การชำระเงินอีกรายการในสเปซนี้ยังไม่ได้ซิงค์ คุณเคลียร์บิลได้เมื่อซิงค์เสร็จแล้ว';

  @override
  String get holdToRecordReleaseToSend => 'กดค้างเพื่อบันทึกเสียง ปล่อยเพื่อส่ง';

  @override
  String get needsReview => 'ต้องตรวจสอบ';

  @override
  String get paywallLifetimeAvailableAfterSubscriptionEnds => 'ยกเลิกการสมัครสมาชิกใน App Store ก่อน คุณซื้อ Lifetime ได้หลังจากสิทธิ์ปัจจุบันหมดอายุ';

  @override
  String get paywallLifetimeAlreadyIncludesPlus => 'Lifetime มีสิทธิ์ใช้งาน Plus รวมอยู่แล้ว ไม่ต้องสมัครสมาชิกอื่นเพิ่ม';

  @override
  String get errorUnexpected => 'เกิดข้อผิดพลาดที่ไม่คาดคิด โปรดลองอีกครั้ง';

  @override
  String get errorTookTooLong => 'ใช้เวลานานเกินไป โปรดลองอีกครั้ง';

  @override
  String get errorTookTooLongSmallerFile => 'ใช้เวลานานเกินไป ลองใช้ไฟล์ที่เล็กลง';

  @override
  String get errorScenarioTimedOut => 'การวิเคราะห์สถานการณ์หมดเวลา โปรดลองอีกครั้ง';

  @override
  String get errorRequestTimedOut => 'คำขอหมดเวลา โปรดลองอีกครั้ง';

  @override
  String get errorEmailImportSettingsUnreadable => 'อ่านการตั้งค่านำเข้าทางอีเมลไม่ได้ โปรดลองอีกครั้ง';

  @override
  String get errorTransactionSyncing => 'ธุรกรรมนี้ยังซิงค์อยู่ รอสักครู่แล้วลองอีกครั้ง';

  @override
  String get errorNoInternet => 'ไม่มีการเชื่อมต่ออินเทอร์เน็ต โปรดตรวจสอบเครือข่ายแล้วลองอีกครั้ง';

  @override
  String get errorNoPermission => 'คุณไม่มีสิทธิ์ทำสิ่งนี้';

  @override
  String get errorSomethingWentWrong => 'เกิดข้อผิดพลาดบางอย่าง โปรดลองอีกครั้ง';

  @override
  String get errorInvitationExpired => 'คำเชิญนี้หมดอายุแล้ว โปรดขอคำเชิญใหม่';

  @override
  String get errorInvitationRevoked => 'คำเชิญนี้ถูกยกเลิกแล้ว';

  @override
  String get errorAlreadyMember => 'คุณเป็นสมาชิกของสเปซนี้อยู่แล้ว';

  @override
  String get errorInvitationInvalid => 'ลิงก์คำเชิญไม่ถูกต้อง โปรดตรวจสอบลิงก์แล้วลองอีกครั้ง';

  @override
  String get errorInvalidRequest => 'คำขอไม่ถูกต้อง โปรดตรวจสอบข้อมูลแล้วลองอีกครั้ง';

  @override
  String get errorCheckInput => 'โปรดตรวจสอบข้อมูลแล้วลองอีกครั้ง';

  @override
  String get errorItemNotFound => 'ไม่พบรายการนั้น';

  @override
  String get errorConflict => 'การดำเนินการนี้ขัดแย้งกับข้อมูลที่มีอยู่';

  @override
  String get errorTooManyRequests => 'มีคำขอมากเกินไป รอสักครู่แล้วลองอีกครั้ง';

  @override
  String get errorServer => 'เซิร์ฟเวอร์ขัดข้อง โปรดลองอีกครั้งในภายหลัง';

  @override
  String get errorImageTooLarge => 'ไฟล์ใหญ่เกินไป โปรดเลือกรูปที่เล็กลง (สูงสุด 5MB)';

  @override
  String get errorInvalidApiKey => 'คีย์ API ไม่ถูกต้อง';

  @override
  String get errorScenarioNotAnalyzed => 'วิเคราะห์สถานการณ์นี้ไม่ได้ โปรดลองอีกครั้ง';

  @override
  String get errorInputNotAnalyzed => 'วิเคราะห์ข้อมูลนี้ไม่ได้ โปรดลองอีกครั้ง';

  @override
  String get errorAiUnavailable => 'บริการ AI ใช้งานไม่ได้ชั่วคราว โปรดลองอีกครั้ง';

  @override
  String get errorRecordingFailed => 'ประมวลผลเสียงที่บันทึกไม่ได้ โปรดลองอีกครั้ง';

  @override
  String get errorBankConnectionUpdate => 'อัปเดตการเชื่อมต่อธนาคารนี้ไม่ได้ในขณะนี้ รอสักครู่แล้วลองอีกครั้ง';

  @override
  String get errorBankSyncCooldown => 'เพิ่งอัปเดตการซิงค์ธนาคารไป ธุรกรรมใหม่จะแสดงโดยอัตโนมัติ';

  @override
  String get errorFeatureUnavailable => 'ฟีเจอร์นี้ใช้งานไม่ได้ชั่วคราว โปรดลองอีกครั้งในภายหลัง';

  @override
  String get errorTransactionGone => 'ธุรกรรมนี้ไม่มีอยู่แล้ว';

  @override
  String get errorAmountTooLarge => 'จำนวนเงินสูงเกินไป โปรดใส่ค่าที่น้อยลง';

  @override
  String get errorCheckRecurring => 'โปรดตรวจสอบรายละเอียดรายการประจำแล้วลองอีกครั้ง';

  @override
  String get errorCheckChanges => 'โปรดตรวจสอบการเปลี่ยนแปลงแล้วลองอีกครั้ง';

  @override
  String get errorItemChanged => 'รายการนี้เพิ่งมีการเปลี่ยนแปลง โปรดรีเฟรชแล้วลองอีกครั้ง';

  @override
  String get errorOurSide => 'เกิดข้อผิดพลาดจากฝั่งเรา โปรดลองอีกครั้ง';

  @override
  String get errorInvalidCredentials => 'ข้อมูลเข้าสู่ระบบไม่ถูกต้อง โปรดตรวจสอบข้อมูล';

  @override
  String get errorAuthFailed => 'ยืนยันตัวตนไม่สำเร็จ โปรดเข้าสู่ระบบอีกครั้ง';

  @override
  String get errorInvalidEmailOrPassword => 'รูปแบบอีเมลหรือรหัสผ่านไม่ถูกต้อง';

  @override
  String get errorAuth => 'เกิดข้อผิดพลาดในการยืนยันตัวตน โปรดลองอีกครั้ง';

  @override
  String get errorRecordExists => 'มีรายการนี้อยู่แล้ว';

  @override
  String get errorRelatedData => 'ดำเนินการไม่ได้เพราะมีข้อมูลที่เกี่ยวข้องอยู่';

  @override
  String get errorNoData => 'ไม่พบข้อมูล';

  @override
  String get errorDatabase => 'เกิดข้อผิดพลาดในฐานข้อมูล';

  @override
  String errorDatabaseDetail(Object message) {
    return 'ข้อผิดพลาดของฐานข้อมูล: $message';
  }

  @override
  String get errorFileNotFound => 'ไม่พบไฟล์';

  @override
  String get errorFileTooLarge => 'ไฟล์ใหญ่เกินไป (สูงสุด 5MB)';

  @override
  String get errorStorage => 'เกิดข้อผิดพลาดของพื้นที่จัดเก็บ';

  @override
  String get browseClearSearch => 'ล้างการค้นหา';

  @override
  String get browseNoToolsFound => 'ไม่มีเครื่องมือที่ตรงกับการค้นหา';

  @override
  String get browseHealthReportDescription => 'ดูสุขภาพการเงินของคุณได้ในพริบตา';

  @override
  String get browseScenarioDescription => 'ถามคำถาม \"ถ้าเกิดว่า\" ก่อนใช้จ่าย';

  @override
  String get browseMembershipDescription => 'จัดการแพ็กเกจและสิทธิ์ใช้งาน Moneko';

  @override
  String get browseAccountOverviewDescription => 'ดูแดชบอร์ดการเงินของคุณ';

  @override
  String get browseBankConnectionsDescription => 'เชื่อมต่อและจัดการบัญชีธนาคาร';

  @override
  String get browseCategoriesDescription => 'ปรับแต่งหมวดหมู่สำหรับธุรกรรมของคุณ';

  @override
  String get browseHomeScreenWidgetsDescription => 'เพิ่มวิดเจ็ต Moneko ลงในหน้าจอโฮม';

  @override
  String get browseSiriDescription => 'ดูวิธีบันทึกรายจ่ายด้วย Siri';

  @override
  String get browseImportDescription => 'นำประวัติการเงินเดิมเข้ามาใน Moneko';

  @override
  String get browseCurrencyConverterDescription => 'ดูอัตราแลกเปลี่ยนของสกุลเงินต่างๆ';

  @override
  String get browseEmailReceiptDescription => 'บันทึกใบเสร็จที่ส่งมายังอีเมล Moneko ของคุณ';

  @override
  String get browseTelegramDescription => 'บันทึกรายจ่ายผ่าน Telegram';

  @override
  String get browseWhatsAppDescription => 'บันทึกรายจ่ายผ่าน WhatsApp';

  @override
  String get browseApplePayDescription => 'บันทึกธุรกรรม Apple Pay โดยอัตโนมัติ';

  @override
  String get browseAndroidCaptureDescription => 'บันทึกธุรกรรมจากการแจ้งเตือนของ Android';

  @override
  String get browseQuickActionDescription => 'เลือกว่าปุ่มลัดหน้าโฮมจะตอบสนองต่ออะไร';

  @override
  String get browsePushNotificationsDescription => 'จัดการการแจ้งเตือนจาก Moneko';

  @override
  String get browseRateDescription => 'บอกเราว่าคุณใช้ Moneko แล้วเป็นอย่างไร';

  @override
  String get browseChangelogDescription => 'ดูว่า Moneko มีอะไรใหม่';

  @override
  String get browseReportBugDescription => 'ส่งรายงานปัญหาให้ทีมงาน';

  @override
  String get browseFeatureRequestDescription => 'แบ่งปันไอเดียเพื่อการปรับปรุงในอนาคต';

  @override
  String yearReviewTitle(String year) {
    return 'สรุปปี $year ของคุณ';
  }

  @override
  String get yearReviewOpen => 'ดูปีของฉัน';

  @override
  String get yearReviewOpenAgain => 'ดูอีกครั้ง';

  @override
  String yearReviewView(String year) {
    return 'ดูสรุปปี $year';
  }

  @override
  String get yearReviewHide => 'ซ่อนการ์ดนี้';

  @override
  String get yearReviewMoved => 'ดูสรุปปีได้ทุกเมื่อที่หน้า “สำรวจ”';

  @override
  String get yearReviewOpenInBrowser => 'เปิดในเบราว์เซอร์';

  @override
  String get importReviewHeading => 'ตรวจสอบการนำเข้า';

  @override
  String get importReviewIntro => 'มีบางรายการที่ต้องให้คุณตรวจสอบ โปรดเลือกค่าที่ถูกต้องเพื่อดำเนินการต่อ';

  @override
  String get importReviewSkipping => 'กำลังข้ามธุรกรรม';

  @override
  String get importReviewSkip => 'ข้ามธุรกรรมนี้';

  @override
  String get importReviewSkippingHint => 'รายการนี้จะไม่ถูกนำเข้า';

  @override
  String get importReviewSkipHint => 'ไม่รวมรายการนี้ในการนำเข้า';

  @override
  String get importReviewSelectAccount => 'เลือกบัญชี';

  @override
  String get importReviewSubmitReview => 'ส่งผลการตรวจสอบ';

  @override
  String get importReviewCompleteAll => 'กรอกให้ครบทุกรายการเพื่อส่ง';

  @override
  String get importReviewFailedTitle => 'นำเข้าไม่สำเร็จ';

  @override
  String get importReviewFailedBody => 'นำเข้าธุรกรรมเหล่านี้ไม่ได้';

  @override
  String get importReviewReady => 'ธุรกรรมที่คุณตรวจสอบแล้วพร้อมใช้งานใน Moneko';

  @override
  String get importReviewItemProcessed => 'ดำเนินการแล้ว';

  @override
  String importReviewReceivedOn(Object date) {
    return 'ได้รับเมื่อ $date';
  }

  @override
  String get importReviewFileUnreadable => 'อ่านไฟล์ไม่ได้';

  @override
  String importReviewTransactionsFound(num count) {
    return 'พบธุรกรรม $count รายการ';
  }

  @override
  String get importReviewAwaiting => 'ธุรกรรมรอการตรวจสอบ';

  @override
  String get importReviewConfirmFailed => 'ยืนยันการนำเข้านี้ไม่ได้ โปรดลองอีกครั้ง';

  @override
  String get importPreparingFile => 'กำลังเตรียมไฟล์...';

  @override
  String get importPdfTooLarge => 'PDF ใหญ่เกินกว่าจะนำเข้าได้ ให้มีขนาดไม่เกิน 20MB หรือแบ่งเป็นไฟล์ย่อย';

  @override
  String get importExcelEmpty => 'ไม่พบข้อมูลในไฟล์ Excel';

  @override
  String get importSessionExpired => 'เซสชันของคุณหมดอายุแล้ว โปรดเข้าสู่ระบบอีกครั้งแล้วนำเข้าใหม่';

  @override
  String get importFileTooLarge => 'ไฟล์ใหญ่เกินกว่าจะนำเข้าได้ โปรดลดขนาดไฟล์แล้วลองอีกครั้ง';

  @override
  String get importPdfTooLong => 'PDF นี้ยาวเกินกว่าจะประมวลผลในครั้งเดียว โปรดแบ่งเป็นไฟล์ย่อย (ไฟล์ละ 1-5 หน้า) แล้วนำเข้าอีกครั้ง';

  @override
  String get importNothingExtracted => 'ดึงธุรกรรมจากไฟล์นี้ไม่ได้ สำหรับ PDF ให้ใช้ใบแจ้งยอดแบบดิจิทัลหรือสแกนที่ชัดกว่านี้';

  @override
  String get importServiceUnavailable => 'บริการนำเข้าใช้งานไม่ได้ชั่วคราว โปรดลองอีกครั้งในอีกสักครู่';

  @override
  String get importFileTooSlow => 'ไฟล์นี้ใช้เวลาประมวลผลนานเกินไป โปรดแบ่ง PDF ขนาดใหญ่เป็นส่วนย่อย (เช่น ส่วนละ 1-5 หน้า) แล้วลองอีกครั้ง';

  @override
  String get importEncodingUnreadable => 'อ่านการเข้ารหัสข้อความของไฟล์ไม่ได้ โปรดส่งออก CSV เป็น UTF-8 แล้วลองอีกครั้ง';

  @override
  String get importAnalyzingPdf => 'กำลังวิเคราะห์ PDF...';

  @override
  String get importFinalizingPdf => 'กำลังสรุปการวิเคราะห์ PDF...';

  @override
  String get importPdfFailed => 'วิเคราะห์ PDF ไม่สำเร็จ';

  @override
  String get importSignInAgain => 'โปรดเข้าสู่ระบบอีกครั้ง แล้วลองนำเข้าไฟล์';

  @override
  String get importNoRowsImported => 'นำเข้าแถวจากไฟล์นี้ไม่ได้เลย โปรดตรวจสอบและแก้ไขแถวที่ไฮไลต์ แล้วลองอีกครั้ง';

  @override
  String get importNothingNew => 'ไม่มีข้อมูลใหม่ให้นำเข้า แถวที่เลือกทั้งหมดซ้ำกับที่มีอยู่';

  @override
  String get importPreparing => 'กำลังเตรียมการนำเข้า...';

  @override
  String get importCouldNotFinish => 'นำเข้าไม่ครบทุกแถว โปรดลองอีกครั้ง';

  @override
  String get importSomeRowsFailed => 'บางแถวนำเข้าไม่ได้ โปรดตรวจสอบไฟล์แล้วลองอีกครั้ง';

  @override
  String get importSavingTransactions => 'กำลังบันทึกธุรกรรม...';

  @override
  String get importBackgroundChooseCurrency => 'เลือกสกุลเงินใน Moneko ก่อน หรือเลือก \"ตรวจสอบก่อนนำเข้า\"';

  @override
  String importBackgroundChooseFile(Object megabytes) {
    return 'เลือกไฟล์ที่ไม่ว่างเปล่า ขนาดไม่เกิน $megabytes MB';
  }

  @override
  String get importBackgroundAlreadyImported => 'ไฟล์นี้นำเข้าไปแล้ว';

  @override
  String get importBackgroundNeedsAttention => 'ไฟล์นี้ต้องได้รับการตรวจสอบ ดูสถานะด้านล่าง';

  @override
  String get importBackgroundAccepted => 'รับไฟล์แล้ว คุณปิด Moneko ได้เลย';

  @override
  String get importBackgroundUnconfirmed => 'ยืนยันการอัปโหลดไม่ได้ ตรวจสอบการเชื่อมต่อแล้วลองอีกครั้งด้วยไฟล์เดิม';

  @override
  String get importBackgroundUploading => 'กำลังอัปโหลดไฟล์…';

  @override
  String importBackgroundUploadingPercent(Object percent) {
    return 'กำลังอัปโหลดไฟล์ · $percent%';
  }

  @override
  String get importBackgroundAction => 'นำเข้าในเบื้องหลัง';

  @override
  String importBackgroundHint(Object destination) {
    return 'จะใช้การตั้งค่าที่ตรวจพบใน$destination เปิด Moneko ไว้จนกว่าระบบจะรับไฟล์';
  }

  @override
  String get importBackgroundSelectedSpace => 'สเปซที่เลือก';

  @override
  String get importBackgroundUploadPending => 'รอการอัปโหลด เลือกไฟล์เดิมเพื่อลองอีกครั้ง';

  @override
  String get importBackgroundQueued => 'อยู่ในคิวบนเซิร์ฟเวอร์ คุณปิด Moneko ได้เลย';

  @override
  String get importBackgroundProcessing => 'กำลังประมวลผลไฟล์บนเซิร์ฟเวอร์…';

  @override
  String importBackgroundProgress(Object processed, Object total) {
    return 'กำลังประมวลผล · $processed จาก $total';
  }

  @override
  String importBackgroundResult(Object imported, Object skipped) {
    return 'เสร็จแล้ว · นำเข้า $imported · ข้าม $skipped';
  }

  @override
  String get importBackgroundFileExpired => 'ไฟล์ที่เก็บไว้หมดอายุแล้ว เลือก \"ตรวจสอบก่อนนำเข้า\" แล้วเลือกไฟล์ต้นฉบับ';

  @override
  String get importBackgroundCheckFile => 'ตรวจสอบไฟล์แล้วลองอีกครั้ง';

  @override
  String get importBackgroundRestartFailed => 'เริ่มงานใหม่ไม่ได้ รีเฟรชแล้วลองอีกครั้ง';

  @override
  String get importBackgroundReload => 'โหลดประวัติการนำเข้าใหม่';

  @override
  String get importHintYnab => 'อัปโหลดไฟล์ที่ส่งออกจาก YNAB (CSV/TSV) หมายเหตุ: เป้าหมายอาจไม่ถูกโอนมาด้วย';

  @override
  String get importHintMonarch => 'อัปโหลด CSV ธุรกรรม (ทุกบัญชี) ไม่บังคับ: CSV ประวัติยอดคงเหลือ';

  @override
  String importHintAppCsv(Object app) {
    return 'อัปโหลด CSV ธุรกรรมที่ส่งออกจาก $app';
  }

  @override
  String get importHintMonthlyCsv => 'อัปโหลด CSV ธุรกรรมรายเดือนอย่างน้อยหนึ่งไฟล์';

  @override
  String get importHintCashew => 'อัปโหลดไฟล์สำรอง (Data File) ของ Cashew (แนะนำ)';

  @override
  String get importHintMint => 'อัปโหลด CSV ธุรกรรมจาก Mint อย่างน้อยหนึ่งไฟล์ (อาจต้องส่งออกหลายครั้ง)';

  @override
  String get importHintGoodbudget => 'อัปโหลด CSV ธุรกรรม';

  @override
  String get importHintSpendee => 'อัปโหลดไฟล์ CSV/XLS ที่ส่งออก (ทุกกระเป๋าเงิน ผู้ใช้ฟรีจำกัด 365 วัน)';

  @override
  String get importHintOther => 'อัปโหลดไฟล์ CSV, XLS/XLSX, TXT หรือ PDF ที่ส่งออกจากเครื่องมือของคุณ';

  @override
  String get importOnboardingPersonalOnly => 'การนำเข้าในขั้นตอนเริ่มต้นนี้จะเข้าบัญชีส่วนตัวของคุณเสมอ';

  @override
  String get importReviewBeforeImporting => 'ตรวจสอบก่อนนำเข้า';

  @override
  String get importPersonalAccount => 'บัญชีส่วนตัว';

  @override
  String get importIssueInvalid => 'ไม่ถูกต้อง';

  @override
  String get importIssueInvalidCategory => 'หมวดหมู่ไม่ถูกต้อง';

  @override
  String get upcomingTransactionsTitle => 'ธุรกรรมที่กำลังจะมาถึง';

  @override
  String get currencyMustStayVisible => 'ต้องแสดงอย่างน้อยหนึ่งสกุลเงิน';

  @override
  String get transactionsDeletedSuccessfully => 'ลบธุรกรรมแล้ว';

  @override
  String get settlementOffsets => 'ยอดหักกลบ';

  @override
  String get settlementExpressNetting => 'หักกลบด่วน';

  @override
  String get settlementOffsetTotals => 'ยอดหักกลบรวม';

  @override
  String get selectMonth => 'เลือกเดือน';

  @override
  String get selectPocket => 'เลือกพ็อกเก็ต';

  @override
  String get noPocketsAvailable => 'ไม่มีพ็อกเก็ตที่ใช้ได้';

  @override
  String get merchantLogo => 'โลโก้ร้านค้า';

  @override
  String get authCompleting => 'กำลังยืนยันตัวตนให้เสร็จสิ้น...';

  @override
  String get authSessionFailed => 'สร้างเซสชันการยืนยันตัวตนไม่ได้';

  @override
  String get authUnexpectedError => 'เกิดข้อผิดพลาดที่ไม่คาดคิดระหว่างการยืนยันตัวตน';

  @override
  String get openSharedSpace => 'เปิดสเปซ';

  @override
  String get budgetWarning => 'คำเตือนงบประมาณ';

  @override
  String get expensesWillAppearHere => 'รายจ่ายจะแสดงที่นี่';

  @override
  String get dashboardReorderHint => 'กดค้างแล้วลากเพื่อจัดเรียงวิดเจ็ต';

  @override
  String familySharingPlanRestored(Object plan) {
    return 'ข่าวดี: แพ็กเกจ $plan ของคุณแชร์ผ่านการแชร์กันในครอบครัวของ Apple เรากู้คืนสิทธิ์ให้บัญชีนี้แล้ว';
  }

  @override
  String appStorePlanRestored(Object plan) {
    return 'ข่าวดี: เรากู้คืนแพ็กเกจ $plan จาก App Store ให้บัญชีนี้แล้ว';
  }

  @override
  String get errorPageCriticalIssue => 'เกิดปัญหาร้ายแรงขณะโหลดแอป';

  @override
  String get whatsAppOpenFailed => 'เปิดลิงก์ WhatsApp ไม่ได้ โปรดติดตั้งเบราว์เซอร์หรือ WhatsApp';

  @override
  String get telegramOpenFailed => 'เปิด Telegram ไม่ได้ โปรดติดตั้ง Telegram หรือเบราว์เซอร์';

  @override
  String get importReviewUnavailableTitle => 'ไม่สามารถตรวจสอบได้';

  @override
  String get importReviewUnavailable => 'ลิงก์ตรวจสอบนี้ใช้ไม่ได้หรือหมดอายุแล้ว';

  @override
  String importReviewItemPosition(Object current, Object total) {
    return 'รายการที่ $current จาก $total';
  }

  @override
  String get importReviewDeclinedTitle => 'ปฏิเสธการนำเข้าแล้ว';

  @override
  String get importReviewDeclinedBody => 'รายการเหล่านี้ไม่ได้ถูกนำเข้า';

  @override
  String get importReviewExpiredTitle => 'ลิงก์ตรวจสอบหมดอายุแล้ว';

  @override
  String get importReviewExpiredBody => 'ลิงก์ตรวจสอบที่ปลอดภัยนี้หมดอายุแล้ว ขอการตรวจสอบใหม่จากบัญชีของคุณ';

  @override
  String get importReviewCompletedBody => 'ดำเนินการกับรายการที่ยืนยันแล้วเรียบร้อย';

  @override
  String get importReviewProcessingBody => 'Moneko กำลังบันทึกรายการที่ยืนยันแล้ว คุณสามารถกลับมาตรวจสอบได้ในอีกสักครู่';

  @override
  String get importReviewItemDuplicate => 'นำเข้าแล้วก่อนหน้านี้';

  @override
  String get importReviewItemDeclined => 'ปฏิเสธแล้ว';

  @override
  String get importReviewItemFailed => 'นำเข้าไม่ได้';

  @override
  String get settledWalletDeleteLocked => 'กระเป๋าเงินนี้มีรายจ่ายที่แชร์กันซึ่งเป็นส่วนหนึ่งของการเคลียร์บิลที่บันทึกไว้แล้ว จึงลบไม่ได้ หากจำเป็นต้องยกเลิกการเคลียร์บิลนั้น โปรดติดต่อฝ่ายช่วยเหลือ';

  @override
  String get pocketTemplateActivities => 'กิจกรรม';

  @override
  String get pocketTemplateBusiness => 'ธุรกิจ';

  @override
  String get pocketTemplateCarReplacement => 'เปลี่ยนรถใหม่';

  @override
  String get pocketTemplateCar => 'รถยนต์';

  @override
  String get pocketTemplateDebtPayoff => 'ชำระหนี้';

  @override
  String get pocketTemplateEssentials => 'ของจำเป็น';

  @override
  String get pocketTemplateEverydayEssentials => 'ของจำเป็นประจำวัน';

  @override
  String get pocketTemplateFamilyNeeds => 'ค่าใช้จ่ายครอบครัว';

  @override
  String get pocketTemplateFitnessWellness => 'ฟิตเนสและสุขภาพ';

  @override
  String get pocketTemplateFoodHosting => 'อาหารและเลี้ยงแขก';

  @override
  String get pocketTemplateFunMoney => 'เงินไว้สนุก';

  @override
  String get pocketTemplateGamesTech => 'เกมและเทคโนโลยี';

  @override
  String get pocketTemplateHomeBills => 'บ้านและบิล';

  @override
  String get pocketTemplateKidsNeeds => 'ของจำเป็นสำหรับเด็ก';

  @override
  String get pocketTemplatePersonalEssentials => 'ของจำเป็นส่วนตัว';

  @override
  String get pocketTemplateRentInternet => 'ค่าเช่าและอินเทอร์เน็ต';

  @override
  String get pocketTemplateSelfCare => 'ดูแลตัวเอง';

  @override
  String get pocketTemplateSharedStuff => 'ของใช้ร่วมกัน';

  @override
  String get pocketTemplateSharedSupplies => 'ของใช้สิ้นเปลืองร่วมกัน';

  @override
  String get pocketTemplateTaxesSetAside => 'ภาษี (กันไว้)';

  @override
  String get pocketTemplateTravelFund => 'กองทุนท่องเที่ยว';

  @override
  String get pocketTemplateTravelSpending => 'ค่าใช้จ่ายท่องเที่ยว';

  @override
  String get pocketTemplateTuitionBooks => 'ค่าเล่าเรียนและหนังสือ';

  @override
  String get pocketTemplateUpgrades => 'อัปเกรด';

  @override
  String get pocketTemplateWellness => 'สุขภาพกายใจ';

  @override
  String get pocketTemplateWork => 'งาน';

  @override
  String get statCount => 'จำนวน';

  @override
  String get statAverage => 'เฉลี่ย';

  @override
  String get statTopMerchant => 'ร้านค้าอันดับต้น';

  @override
  String get settledBy => 'ชำระโดย';

  @override
  String settledByName(Object name) {
    return 'ชำระโดย $name';
  }

  @override
  String get settledByYou => 'ชำระโดยคุณ';

  @override
  String spaceOverviewTitle(Object name) {
    return 'ภาพรวมของ $name';
  }

  @override
  String selectedColumnName(Object column) {
    return 'เลือกแล้ว: $column';
  }

  @override
  String get supportSnapshotHint => 'ข้อมูลสำหรับฝ่ายสนับสนุน (ส่งภาพหน้าจอ)';

  @override
  String get appErrorTitle => 'Moneko พบข้อผิดพลาด';

  @override
  String get appErrorRestart => 'เกิดข้อผิดพลาด โปรดเริ่มแอปใหม่';

  @override
  String transactionsSelectedCount(Object count) {
    return 'เลือกไว้ $count รายการ';
  }

  @override
  String importSourceName(Object app) {
    return 'แหล่งที่มา: $app';
  }

  @override
  String get onboardingGuideHello => 'สวัสดี เราคือ Moneko! เลือกสิ่งที่อยากทำก่อนได้เลย ที่เหลือค่อยทำทีหลัง';

  @override
  String get onboardingGuideTrack => 'ความคิดดีเลย! เลือกสักอย่างเพื่อเริ่ม อีกอย่างทำเมื่อไหร่ก็ได้';

  @override
  String get onboardingGuideJoin => 'เย้ ช่วยกันแล้วง่ายกว่าเยอะ! มีลิงก์ไหม?';

  @override
  String get onboardingGuideBudget => 'ได้เลย มาทำงบกัน! เลือกสกุลเงินก่อน แล้วตอบคำถามสั้นๆ ไม่กี่ข้อ';

  @override
  String get onboardingGuidePlan => 'แท่นแท๊น! นี่คือแผนเริ่มต้นของคุณ เปลี่ยนได้ทุกเมื่อ';

  @override
  String get onboardingGuideHome => 'มาเริ่มจากเรื่องบ้านกันก่อน!';

  @override
  String get onboardingGuideSharedBills => 'หารบิลกับใครไหม? เราช่วยให้แฟร์ได้';

  @override
  String get onboardingGuideSubscriptions => 'หนัง เพลง แอป... เล็กๆ น้อยๆ รวมกันก็เยอะนะ!';

  @override
  String get onboardingGuideEatingOut => 'อร่อย! คำถามโปรดของเราเลย';

  @override
  String get onboardingGuideLifestyle => 'แต่ละคนไม่เหมือนกัน แบบไหนใกล้เคียงคุณที่สุด?';

  @override
  String get onboardingGuideGoal => 'เป้าหมายของเราคืออะไร? เราอยู่ข้างคุณ!';

  @override
  String get onboardingGuideSavings => 'ข้อสุดท้ายแล้ว! นิดเดียวก็มีความหมาย';

  @override
  String get onboardingGuideReadyBudget => 'แผนของคุณดีมาก! มาสร้างบัญชีก่อนเพื่อบันทึกไว้ แล้วเราจะช่วยเรื่องที่เหลือเอง';

  @override
  String get onboardingGuideReadyTrack => 'เข้าใจแล้ว คุณอยากรู้ว่าเงินไปไหน! มาสร้างบัญชีก่อน แล้วเราจะบันทึกรายจ่ายแรกด้วยกัน';

  @override
  String get onboardingGuideReadyImport => 'เข้าใจแล้ว คุณอยากนำรายการเข้ามา! มาสร้างบัญชีก่อน แล้วเราจะช่วยนำเข้าให้';

  @override
  String get onboardingGuideReadySplit => 'เข้าใจแล้ว คุณอยากหารค่าใช้จ่าย! มาสร้างบัญชีก่อน แล้วเราจะช่วยชวนคนของคุณเข้ามา';

  @override
  String get onboardingGuideGo => 'ไปกันเลย!';

  @override
  String get onboardingGuideInvite => 'มีคนรอคุณอยู่! มาสร้างบัญชีก่อน แล้วเราจะพาไปที่สเปซของคุณ';

  @override
  String get onboardingGuideTrackBudget => 'เลือกได้ดีมาก! มาตั้งงบกันก่อน จะได้เห็นเสมอว่าเหลือเท่าไร';

  @override
  String get onboardingGuideSplitBudget => 'แบ่งกันดีที่สุด! มาตั้งงบให้สเปซร่วมกันก่อน';

  @override
  String get onboardingGuideReadySplitBudget => 'งบร่วมของคุณดีมาก! มาสร้างบัญชีก่อน แล้วเราจะสร้างสเปซและใส่งบไว้ที่นั่น';

  @override
  String get onboardingGuideHeardAbout => 'ยินดีต้อนรับ! แตะเลือกหนึ่งข้อ แล้วเริ่มกันเลย';

  @override
  String get onboardingHeardAboutForgot => 'จำไม่ได้';

  @override
  String get onboardingMakingPlanTitle => 'กำลังสร้างแผนของคุณ';

  @override
  String get onboardingGuideMakingAnswers => 'ขอดูคำตอบของคุณก่อนนะ...';

  @override
  String get onboardingGuideMakingPockets => 'กำลังเลือกพ็อกเก็ตที่เหมาะกับคุณ...';

  @override
  String get onboardingGuideMakingAmounts => 'ต่อไปเป็นจำนวนเงิน... ใกล้เสร็จแล้ว!';

  @override
  String get loggingRemindersTitle => 'การเตือนให้บันทึกรายจ่าย';

  @override
  String get transactionsByOthersTitle => 'ธุรกรรมของสมาชิกคนอื่น';

  @override
  String get bankPaymentsToCheck => 'รายการที่ต้องตรวจสอบ';

  @override
  String bankPaymentsToCheckCount(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'มี $count รายการที่ต้องตรวจสอบ',
    );
    return '$_temp0';
  }

  @override
  String get bankPaymentsAlreadyCount => 'รวมอยู่ในยอดแล้ว แค่ตอบสั้นๆ ตัวเลขก็จะตรงยิ่งขึ้น';

  @override
  String get bankPaymentsAllSorted => 'เรียบร้อยแล้ว';

  @override
  String get bankPaymentsAllSortedHint => 'ตอนนี้ไม่มีรายการที่ต้องตรวจสอบ';

  @override
  String get bankPaymentsSortWithAi => 'จัดหมวดหมู่ด้วย AI';

  @override
  String get bankPaymentsSortWithAiHint => 'บางรายการธนาคารไม่ได้ระบุหมวดหมู่ AI ช่วยหาให้ได้';

  @override
  String get bankPaymentAnswerRefused => 'รายการนี้มีการเปลี่ยนแปลง จึงไม่ได้บันทึกคำตอบของคุณ';

  @override
  String get bankPaymentPairTitle => 'เป็นรายการเดียวกันหรือไม่';

  @override
  String get bankPaymentPairEntry => 'รายการที่คุณบันทึก';

  @override
  String get bankPaymentPairBank => 'จากธนาคารของคุณ';

  @override
  String get bankPaymentPairSame => 'รายการเดียวกัน';

  @override
  String get bankPaymentPairDifferent => 'คนละรายการ';

  @override
  String get bankPaymentMatched => 'ตรงกับรายการของธนาคาร';

  @override
  String get bankPaymentNotTheSame => 'ไม่ใช่รายการเดียวกัน';

  @override
  String bankTransfersNotCounted(num count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count รายการที่ไม่นับรวม',
    );
    return '$_temp0';
  }

  @override
  String get bankTransfersNotCountedHint => 'เงินที่แค่ย้าย กู้ยืม หรือชำระคืน แตะรายการหากเป็นอย่างอื่น';

  @override
  String get bankPaymentDebt => 'จ่ายบัตรเครดิตหรือเงินกู้';

  @override
  String get bankPaymentLoan => 'เงินจากการกู้';

  @override
  String get bankPaymentCashOut => 'ถอนเงินสด';

  @override
  String get bankPaymentCashIn => 'ฝากเงินสด';

  @override
  String get bankPaymentOther => 'อย่างอื่น';

  @override
  String get bankPaymentCountsAsSpending => 'นับเป็นรายจ่าย';

  @override
  String get bankPaymentCountsAsIncome => 'นับเป็นรายรับ';

  @override
  String get bankPaymentLowersSpending => 'หักออกจากรายจ่าย';

  @override
  String get bankPaymentDoesNotCount => 'ไม่นับรวม';

  @override
  String get bankPaymentSimilarToo => 'ใช้กับรายการที่คล้ายกันด้วย ทั้งตอนนี้และต่อไป';

  @override
  String get bankPaymentLetMonekoDecide => 'ให้ Moneko ตัดสินใจ';

  @override
  String bankConnectedTitle(Object bank) {
    return 'เชื่อมต่อ $bank แล้ว';
  }

  @override
  String get bankConnectedTitleUnnamed => 'เชื่อมต่อธนาคารแล้ว';

  @override
  String get bankImportRunning => 'กำลังดึงรายการของคุณ ไม่ต้องรอ ระบบจะทำต่อเอง';

  @override
  String get bankImportHistory => 'รายการล่าสุดมาแล้ว รายการเก่ากว่านี้จะตามมาเอง';

  @override
  String get bankImportDone => 'รายการของคุณมาครบแล้ว';

  @override
  String get bankImportDelayed => 'ธนาคารใช้เวลานานกว่าปกติเล็กน้อย รายการของคุณจะเข้ามาเอง';

  @override
  String get bankWalletsHint => 'แตะกระเป๋าเงินเพื่อแก้ไข';

  @override
  String get bankConnectionsSpaceManageRestricted => 'เฉพาะเจ้าของสเปซหรือผู้ดูแลสเปซเท่านั้นที่จัดการการเชื่อมต่อธนาคารได้';

  @override
  String get bankAccountKindChecking => 'บัญชีกระแสรายวัน';

  @override
  String get bankAccountKindSavings => 'บัญชีออมทรัพย์';

  @override
  String get bankAccountKindCreditCard => 'บัตรเครดิต';

  @override
  String get bankAccountKindLoan => 'เงินกู้';

  @override
  String get aiProcessingTitle => 'การประมวลผลด้วย AI';

  @override
  String get aiProcessingDescription => 'ใช้กับใบเสร็จ เสียง แชต การบันทึกจากการแจ้งเตือน การนำเข้าจากอีเมล และคำแนะนำ ธนาคารของคุณยังซิงค์ได้แม้ไม่ใช้ AI';

  @override
  String get aiConsentDeny => 'ไม่อนุญาต';

  @override
  String get aiProcessingOff => 'AI ใน Moneko ปิดอยู่ หากต้องการใช้ฟีเจอร์นี้ ให้เปิดการประมวลผลด้วย AI ในการตั้งค่าของ Moneko';

  @override
  String get captureNeedsAi => 'Moneko อ่านการแจ้งเตือนด้วย AI หากปิดการประมวลผลด้วย AI จะไม่มีการเพิ่มรายการใด ๆ';

  @override
  String get capturePrivacyNote => 'AI อ่านเฉพาะการแจ้งเตือนของแอปที่คุณเลือก Moneko ไม่ขายข้อมูลของคุณเด็ดขาด';

  @override
  String get notificationCaptureMissingAttribution => 'Moneko ยืนยันผู้รับหรือแหล่งที่มาไม่ได้ ตรวจรายการของคุณก่อนเพิ่มรายการนี้เอง';

  @override
  String get notificationCaptureUnresolvedCurrency => 'Moneko ยืนยันสกุลเงินไม่ได้ ตรวจรายการของคุณก่อนเพิ่มรายการนี้เอง';

  @override
  String get notificationCaptureUnverified => 'Moneko ยืนยันรายละเอียดไม่ได้ ตรวจรายการของคุณก่อนเพิ่มรายการนี้เอง';

  @override
  String get recurringEndsBeforeStart => 'วันจบอยู่ก่อนวันเริ่ม';

  @override
  String get invitationEmailNotSent => 'สร้างคำเชิญแล้ว แต่ส่งอีเมลไม่ได้ แชร์ลิงก์ด้านล่างแทนได้เลย';

  @override
  String get sharedBudgetExists => 'มีงบสำหรับสกุลเงินและรอบเวลานี้อยู่แล้ว';

  @override
  String deleteTransactionsTitle(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: 'ลบ $count รายการไหม?',
      one: 'ลบรายการนี้ไหม?',
    );
    return '$_temp0';
  }

  @override
  String get categoryRuleFrom => 'แทนที่';

  @override
  String get categoryRuleTo => 'ใช้';

  @override
  String get exportedAt => 'ส่งออกเมื่อ';

  @override
  String get exportRecordedBy => 'เพิ่มโดย';

  @override
  String get exportFinancialActivity => 'ลักษณะธุรกรรม';

  @override
  String get exportBankStatus => 'สถานะที่ธนาคาร';

  @override
  String get exportItems => 'รายการสินค้า';

  @override
  String get exportPosted => 'ลงบัญชีแล้ว';

  @override
  String get exportRecordedPayment => 'บันทึกการจ่ายแล้ว';

  @override
  String get exportBankRecurring => 'ธนาคารตรวจพบ';

  @override
  String get plaidCashMovement => 'การเคลื่อนไหวของเงินสด';

  @override
  String get allTransactions => 'ธุรกรรมทั้งหมด';

  @override
  String get categoryEmergencyFund => 'เงินสำรองฉุกเฉิน';

  @override
  String get categoryKitchenSupplies => 'ของใช้ในครัว';

  @override
  String get categoryPropertyTax => 'ภาษีที่ดินและบ้าน';

  @override
  String get categoryTools => 'เครื่องมือช่าง';

  @override
  String get categoryGarden => 'สวน';

  @override
  String get categoryFamilyOutings => 'เที่ยวกับครอบครัว';

  @override
  String get categoryParks => 'สวนสาธารณะ';

  @override
  String get categoryLibrary => 'ห้องสมุด';

  @override
  String get categorySpecialists => 'แพทย์เฉพาะทาง';

  @override
  String get categoryHealthyFood => 'อาหารเพื่อสุขภาพ';

  @override
  String get categoryAlcohol => 'เครื่องดื่มแอลกอฮอล์';

  @override
  String get categorySoda => 'น้ำอัดลม';

  @override
  String get categoryCleaningServices => 'บริการทำความสะอาด';

  @override
  String get categoryToiletries => 'ของใช้ในห้องน้ำ';

  @override
  String get categoryCarWash => 'ล้างรถ';

  @override
  String get categoryWearables => 'อุปกรณ์สวมใส่อัจฉริยะ';

  @override
  String get categoryCoaching => 'โค้ชส่วนตัว';

  @override
  String get categoryMealPrep => 'เตรียมอาหารล่วงหน้า';
}
