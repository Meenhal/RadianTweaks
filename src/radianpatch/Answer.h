#import "Support.h"

/// Radian asks its developer for updates about a second after it opens, with or without tweaks, and saves the
/// answer in its preferences. A few seconds later it notices the tweaks and stops asking until it opens again.
/// This only reads the answer.
typedef NS_ENUM(NSInteger, Answer) {
    AnswerNone,      ///< nothing new yet
    AnswerFailed,    ///< Radian asked, but no answer came
    AnswerCurrent,   ///< this is the newest Radian
    AnswerUpdate,    ///< there's an update
};

/// Remembers the last answer, so a new one can be told apart. Call it before opening Radian.
void forgetAnswer(void);
/// The version of the update in the last answer, or nil if there was none or Radian already has it.
NSString *answeredUpdate(void);
/// When the last answer came, or nil if there's none that still counts. Radian's developer lets them expire after two days.
NSDate *answered(void);
/// Waits for a new answer while Radian is open. `update` is set to the version that's out.
Answer waitForAnswer(NSString **update);
