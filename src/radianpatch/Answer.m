#import "Answer.h"

static NSData *sDecision;
static NSDate *sAttempt;

static id saved(NSString *key) {
    NSString *domain = env("RADIANPATCH_ANSWERS") ?: @"studio.lustral.browser";
    CFPreferencesAppSynchronize((__bridge CFStringRef)domain);
    return CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, (__bridge CFStringRef)domain));
}

static NSData *decision(void) {
    id value = saved(@"updates.decision");
    return [value isKindOfClass:NSData.class] ? value : nil;
}

static NSDate *attempt(void) {
    id value = saved(@"updates.lastAttempt");
    return [value isKindOfClass:NSDate.class] ? value : nil;
}

void forgetAnswer(void) {
    sDecision = decision();
    sAttempt = attempt();
}

static NSDictionary *dictionary(NSData *data) {
    id value = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
    return [value isKindOfClass:NSDictionary.class] ? value : nil;
}

static NSDictionary *contents(NSData *data) {
    NSString *payload = dictionary(data)[@"payload"];
    if (![payload isKindOfClass:NSString.class]) return nil;
    payload = [[payload stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    payload = [payload stringByPaddingToLength:(payload.length + 3) / 4 * 4 withString:@"=" startingAtIndex:0];
    return dictionary([[NSData alloc] initWithBase64EncodedString:payload options:0]);
}

/// What the answer says, or AnswerNone if it doesn't look like one. Then nothing is assumed from it.
static Answer meaning(NSData *data, NSString **update) {
    id found = contents(data)[@"update"];
    if (found == NSNull.null) return AnswerCurrent;
    if (![found isKindOfClass:NSDictionary.class]) return AnswerNone;
    if ([found[@"version"] isKindOfClass:NSString.class]) *update = found[@"version"];
    return AnswerUpdate;
}

NSString *answeredUpdate(void) {
    NSString *update;
    NSData *last = decision();
    if (meaning(last, &update) != AnswerUpdate || !update) return nil;
    NSComparisonResult newer = [update compare:infoValue(@"CFBundleShortVersionString") ?: @"" options:NSNumericSearch];
    // A security update can have the same version and a higher build.
    id build = contents(last)[@"update"][@"build"];
    if (newer == NSOrderedSame && [build isKindOfClass:NSNumber.class]) newer = [[build stringValue] compare:infoValue(@"CFBundleVersion") ?: @"" options:NSNumericSearch];
    return newer == NSOrderedDescending ? update : nil;
}

NSDate *answered(void) {
    NSString *update;
    NSData *last = decision();
    NSDictionary *answer = contents(last);
    id came = answer[@"issuedAt"], expires = answer[@"expiresAt"];
    if (meaning(last, &update) == AnswerNone || ![came isKindOfClass:NSNumber.class] || ![expires isKindOfClass:NSNumber.class]) return nil;
    return [expires doubleValue] > NSDate.date.timeIntervalSince1970 ? [NSDate dateWithTimeIntervalSince1970:[came doubleValue]] : nil;
}

Answer waitForAnswer(NSString **update) {
    NSDate *asked, *start = NSDate.date;
    BOOL seen = NO;
    while (-start.timeIntervalSinceNow < 60) {
        BOOL open = radianPID() != 0;
        seen = seen || open;
        if (!open && (seen || -start.timeIntervalSinceNow > 10)) break;
        NSData *now = decision();
        if (now && ![now isEqual:sDecision]) return meaning(now, update);
        NSDate *last = attempt();
        if (!asked && last && ![last isEqual:sAttempt]) asked = NSDate.date;
        if (asked && -asked.timeIntervalSinceNow > (testing() ? 2 : 20)) return AnswerFailed;
        usleep(250000);
    }
    return AnswerNone;
}
