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

/// What the answer says, or AnswerNone if it doesn't look like one. Then nothing is assumed from it.
static Answer meaning(NSData *data, NSString **update) {
    NSString *payload = dictionary(data)[@"payload"];
    if (![payload isKindOfClass:NSString.class]) return AnswerNone;
    payload = [[payload stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
    payload = [payload stringByPaddingToLength:(payload.length + 3) / 4 * 4 withString:@"=" startingAtIndex:0];
    NSDictionary *answer = dictionary([[NSData alloc] initWithBase64EncodedString:payload options:0]);
    id found = answer[@"update"];
    if (found == NSNull.null) return AnswerCurrent;
    if (![found isKindOfClass:NSDictionary.class]) return AnswerNone;
    if ([found[@"version"] isKindOfClass:NSString.class]) *update = found[@"version"];
    return AnswerUpdate;
}

NSString *answeredUpdate(void) {
    NSString *update;
    return meaning(decision(), &update) == AnswerUpdate ? update : nil;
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
